local MAX_PREVIEW_COMMITS = 3
local DISMISSED_STATE_FILENAME = "dismissed.json"

local isChecking = false
local checkGeneration = 0
local latestRepos = {}
local dismissedHashes = {}
local lastDismissNonce = 0

local function trim(text)
	if not text then
		return ""
	end
	return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

local function parseCommitSubjects(stdout)
	local subjects = {}
	for line in string.gmatch(stdout or "", "([^\r\n]+)") do
		local cleaned = trim(line)
		if cleaned ~= "" then
			table.insert(subjects, cleaned)
		end
	end
	return subjects
end

local function readSettings()
	local rawRepos = noctalia.getConfig("repos")
	local rawRemotes = noctalia.getConfig("remotes")
	local rawBranches = noctalia.getConfig("branches")
	local defaultRemote = noctalia.getConfig("remote") or "origin"
	local defaultBranch = noctalia.getConfig("branch") or "main"

	local repos = {}
	if type(rawRepos) == "table" then
		for name, rawPath in pairs(rawRepos) do
			if type(name) == "string" and type(rawPath) == "string" and rawPath ~= "" then
				local repoRemote = type(rawRemotes) == "table" and rawRemotes[name] or ""
				local repoBranch = type(rawBranches) == "table" and rawBranches[name] or ""
				table.insert(repos, {
					name = name,
					displayPath = rawPath,
					path = noctalia.expandPath(rawPath),
					remote = repoRemote ~= "" and repoRemote or defaultRemote,
					branch = repoBranch ~= "" and repoBranch or defaultBranch,
				})
			end
		end
	end
	table.sort(repos, function(a, b)
		return a.name < b.name
	end)

	local intervalSeconds = tonumber(noctalia.getConfig("interval_seconds")) or 3600
	return {
		repos = repos,
		intervalMs = math.max(intervalSeconds, 60) * 1000,
	}
end

local function applyPollInterval()
	local settings = readSettings()
	noctalia.setUpdateInterval(settings.intervalMs)
end

local function dismissedFilePath()
	local dataDir = noctalia.pluginDataDir()
	if type(dataDir) ~= "string" or dataDir == "" then
		return nil
	end
	return dataDir .. "/" .. DISMISSED_STATE_FILENAME
end

local function loadDismissedHashes()
	local filePath = dismissedFilePath()
	if not filePath then
		return {}
	end
	local contents = noctalia.readFile(filePath)
	if type(contents) ~= "string" or contents == "" then
		return {}
	end
	local decoded = noctalia.json.decode(contents)
	if type(decoded) ~= "table" then
		return {}
	end
	local sanitized = {}
	for repoName, remoteHash in pairs(decoded) do
		if type(repoName) == "string" and type(remoteHash) == "string" and remoteHash ~= "" then
			sanitized[repoName] = remoteHash
		end
	end
	return sanitized
end

local function saveDismissedHashes()
	local filePath = dismissedFilePath()
	if not filePath then
		return
	end
	local encoded = noctalia.json.encode(dismissedHashes)
	if type(encoded) == "string" then
		noctalia.writeFile(filePath, encoded)
	end
end

local function isRepoDismissed(repo)
	return repo.outOfSync
		and type(repo.remoteHash) == "string"
		and repo.remoteHash ~= ""
		and dismissedHashes[repo.name] == repo.remoteHash
end

local function pruneStaleDismissals(allRepos)
	local reposByName = {}
	for _, repo in ipairs(allRepos) do
		reposByName[repo.name] = repo
	end

	local changed = false
	for repoName, dismissedHash in pairs(dismissedHashes) do
		local repo = reposByName[repoName]
		if not repo then
			dismissedHashes[repoName] = nil
			changed = true
		elseif repo.remoteChecked ~= false then
			if not repo.outOfSync or repo.remoteHash ~= dismissedHash then
				dismissedHashes[repoName] = nil
				changed = true
			end
		end
	end
	if changed then
		saveDismissedHashes()
	end
end

local function repoSortRank(repo)
	if repo.outOfSync and not repo.dismissed then
		return 1
	end
	if repo.outOfSync then
		return 2
	end
	return 3
end

local function applyDisplayState(allRepos)
	latestRepos = allRepos
	for _, repo in ipairs(latestRepos) do
		repo.dismissed = isRepoDismissed(repo)
	end

	table.sort(latestRepos, function(a, b)
		local rankA = repoSortRank(a)
		local rankB = repoSortRank(b)
		if rankA ~= rankB then
			return rankA < rankB
		end
		return a.name < b.name
	end)

	local visibleOutOfSyncNames = {}
	for _, repo in ipairs(latestRepos) do
		if repo.outOfSync and not repo.dismissed then
			table.insert(visibleOutOfSyncNames, repo.name)
		end
	end

	noctalia.state.set("repos", latestRepos)
	noctalia.state.set("checking", isChecking)

	if #visibleOutOfSyncNames > 0 then
		barWidget.setText(tostring(#visibleOutOfSyncNames))
		barWidget.setTooltip("Out of sync: " .. table.concat(visibleOutOfSyncNames, ", "))
		barWidget.setVisible(true)
	else
		barWidget.setText("")
		barWidget.clearTooltip()
		barWidget.setVisible(false)
	end
end

local function applyResults(allRepos)
	pruneStaleDismissals(allRepos)
	applyDisplayState(allRepos)
end

local function dismissTargets(targets)
	if type(targets) ~= "table" then
		return
	end
	local changed = false
	for repoName, remoteHash in pairs(targets) do
		if type(repoName) == "string" and type(remoteHash) == "string" and remoteHash ~= "" then
			if dismissedHashes[repoName] ~= remoteHash then
				dismissedHashes[repoName] = remoteHash
				changed = true
			end
		end
	end
	if changed then
		saveDismissedHashes()
	end
	applyDisplayState(latestRepos)
end

local function dismissAllOutOfSync()
	local targets = {}
	for _, repo in ipairs(latestRepos) do
		if repo.outOfSync and type(repo.remoteHash) == "string" and repo.remoteHash ~= "" then
			targets[repo.name] = repo.remoteHash
		end
	end
	dismissTargets(targets)
end

local function resetDismissals()
	dismissedHashes = {}
	saveDismissedHashes()
	applyDisplayState(latestRepos)
end

local function checkAllRepos()
	if isChecking then
		return
	end

	local settings = readSettings()
	if #settings.repos == 0 then
		applyResults({})
		return
	end

	isChecking = true
	checkGeneration = checkGeneration + 1
	local currentGen = checkGeneration
	noctalia.state.set("checking", true)

	local remaining = #settings.repos
	local results = {}

	local function finishRepo(entry)
		if currentGen ~= checkGeneration then
			return
		end
		table.insert(results, entry)
		remaining = remaining - 1
		if remaining <= 0 then
			isChecking = false
			applyResults(results)
		end
	end

	for _, repo in ipairs(settings.repos) do
		noctalia.runAsync({ "git", "-C", repo.path, "rev-parse", repo.branch }, function(localResult)
			if currentGen ~= checkGeneration then
				return
			end
			if localResult.exitCode ~= 0 then
				finishRepo({
					name = repo.name,
					displayPath = repo.displayPath,
					path = repo.path,
					remote = repo.remote,
					branch = repo.branch,
					outOfSync = false,
					remoteChecked = false,
					behindCount = 0,
					commits = {},
					localHash = "",
					remoteHash = "",
				})
				return
			end

			local localHash = trim(localResult.stdout)
			if localHash == "" then
				finishRepo({
					name = repo.name,
					displayPath = repo.displayPath,
					path = repo.path,
					remote = repo.remote,
					branch = repo.branch,
					outOfSync = false,
					remoteChecked = false,
					behindCount = 0,
					commits = {},
					localHash = "",
					remoteHash = "",
				})
				return
			end

			noctalia.runAsync(
				{ "git", "-C", repo.path, "ls-remote", repo.remote, "-h", "refs/heads/" .. repo.branch },
				function(remoteResult)
					if currentGen ~= checkGeneration then
						return
					end

					local remoteHash = remoteResult.exitCode == 0
							and string.match(remoteResult.stdout or "", "^(%x+)")
						or nil

					if not remoteHash or remoteHash == "" or remoteHash == localHash then
						finishRepo({
							name = repo.name,
							displayPath = repo.displayPath,
							path = repo.path,
							remote = repo.remote,
							branch = repo.branch,
							outOfSync = false,
							remoteChecked = remoteResult.exitCode == 0,
							behindCount = 0,
							commits = {},
							localHash = string.sub(localHash, 1, 7),
							remoteHash = string.sub(remoteHash or localHash, 1, 7),
						})
						return
					end

					noctalia.runAsync({
						"git",
						"-C",
						repo.path,
						"-c",
						"core.hooksPath=/dev/null",
						"-c",
						"core.fsmonitor=false",
						"fetch",
						"--no-tags",
						repo.remote,
						repo.branch,
					}, function(fetchResult)
						if currentGen ~= checkGeneration then
							return
						end
						if fetchResult.exitCode ~= 0 then
							finishRepo({
								name = repo.name,
								displayPath = repo.displayPath,
								path = repo.path,
								remote = repo.remote,
								branch = repo.branch,
								outOfSync = true,
								behindCount = 0,
								commits = {},
								localHash = string.sub(localHash, 1, 7),
								remoteHash = string.sub(remoteHash, 1, 7),
							})
							return
						end

						noctalia.runAsync(
							{ "git", "-C", repo.path, "log", "--format=%s", repo.branch .. "..FETCH_HEAD" },
							function(logResult)
								if currentGen ~= checkGeneration then
									return
								end
								local allSubjects = logResult.exitCode == 0 and parseCommitSubjects(logResult.stdout)
									or {}
								local preview = {}
								for i = 1, math.min(#allSubjects, MAX_PREVIEW_COMMITS) do
									table.insert(preview, allSubjects[i])
								end

								finishRepo({
									name = repo.name,
									displayPath = repo.displayPath,
									path = repo.path,
									remote = repo.remote,
									branch = repo.branch,
									outOfSync = true,
									behindCount = #allSubjects,
									commits = preview,
									localHash = string.sub(localHash, 1, 7),
									remoteHash = string.sub(remoteHash, 1, 7),
								})
							end
						)
					end)
				end
			)
		end)
	end
end

noctalia.state.watch("refresh_nonce", function()
	checkAllRepos()
end)

noctalia.state.watch("dismiss_request", function()
	local request = noctalia.state.get("dismiss_request")
	if type(request) ~= "table" then
		return
	end
	local nonce = tonumber(request.nonce) or 0
	if nonce <= lastDismissNonce then
		return
	end
	lastDismissNonce = nonce
	dismissTargets(request.targets)
end)

dismissedHashes = loadDismissedHashes()
applyPollInterval()
barWidget.setGlyph("refresh")
barWidget.setText("")
barWidget.setVisible(false)
checkAllRepos()

function update()
	checkAllRepos()
end

function onConfigChanged()
	applyPollInterval()
	checkAllRepos()
end

function onClick()
	noctalia.togglePanel("local/git_sync:panel")
end

function onIpc(event)
	if event == "refresh" then
		checkAllRepos()
	elseif event == "clear" then
		dismissAllOutOfSync()
	elseif event == "reset" then
		resetDismissals()
	end
end
