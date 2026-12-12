local MAX_PREVIEW_COMMITS = 3
local DISMISSED_STATE_FILENAME = "dismissed.json"

local isChecking = false
local pendingRecheck = false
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

local function parseCommitEntries(stdout)
	local entries = {}
	for line in string.gmatch(stdout or "", "([^\r\n]+)") do
		local hash, rawSubject = string.match(line, "^(%x+)\t(.*)$")
		if hash then
			local cleanedSubject = trim(rawSubject)
			table.insert(entries, {
				hash = hash,
				subject = cleanedSubject ~= "" and cleanedSubject or string.sub(hash, 1, 7),
			})
		end
	end
	return entries
end

local function previewSubjects(entries)
	local subjects = {}
	for i = 1, math.min(#entries, MAX_PREVIEW_COMMITS) do
		table.insert(subjects, entries[i].subject)
	end
	return subjects
end

local function intersectCommitEntries(branchEntries, headMissingEntries)
	local headMissingSet = {}
	for _, entry in ipairs(headMissingEntries) do
		headMissingSet[entry.hash] = true
	end

	local effective = {}
	for _, entry in ipairs(branchEntries) do
		if headMissingSet[entry.hash] then
			table.insert(effective, entry)
		end
	end
	return effective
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
					branchExplicit = repoBranch ~= "",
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

	local visibleOutOfSyncLabels = {}
	for _, repo in ipairs(latestRepos) do
		if repo.outOfSync and not repo.dismissed then
			local label = repo.name
			if repo.isDetached then
				label = label .. " (detached)"
			elseif repo.onTrackedBranch == false and type(repo.currentBranch) == "string" and repo.currentBranch ~= "" then
				label = label .. " (on " .. repo.currentBranch .. ")"
			end
			table.insert(visibleOutOfSyncLabels, label)
		end
	end

	noctalia.state.set("repos", latestRepos)
	noctalia.state.set("checking", isChecking)

	if #visibleOutOfSyncLabels > 0 then
		barWidget.setText(tostring(#visibleOutOfSyncLabels))
		barWidget.setTooltip("Out of sync: " .. table.concat(visibleOutOfSyncLabels, ", "))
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

local function parseRemoteHeadBranch(remote, stdout)
	local ref = trim(stdout)
	local prefix = "refs/remotes/" .. remote .. "/"
	if string.sub(ref, 1, #prefix) ~= prefix then
		return nil
	end
	local branch = string.sub(ref, #prefix + 1)
	if branch == "" then
		return nil
	end
	return branch
end

local function makeRepoEntry(repo, trackedBranch, overrides)
	return {
		name = repo.name,
		displayPath = repo.displayPath,
		path = repo.path,
		remote = repo.remote,
		branch = trackedBranch,
		currentBranch = overrides.currentBranch or "",
		isDetached = overrides.isDetached == true,
		onTrackedBranch = overrides.onTrackedBranch == true,
		statusKind = overrides.statusKind or "synced",
		outOfSync = overrides.outOfSync == true,
		remoteChecked = overrides.remoteChecked == true,
		behindCount = overrides.behindCount or 0,
		commits = overrides.commits or {},
		localHash = overrides.localHash or "",
		remoteHash = overrides.remoteHash or "",
		headHash = overrides.headHash or "",
	}
end

local function checkAllRepos()
	if isChecking then
		pendingRecheck = true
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
			if pendingRecheck then
				pendingRecheck = false
				checkAllRepos()
			end
		end
	end

	local function checkRepo(repo)
		local function isStale()
			return currentGen ~= checkGeneration
		end

		local function compareAgainstCheckedOutHead(
			trackedBranch,
			currentBranch,
			isDetached,
			onTrackedBranch,
			shortLocalHash,
			shortRemoteHash,
			shortHeadHash,
			branchEntries
		)
			local function finishCheckedOut(overrides)
				finishRepo(makeRepoEntry(repo, trackedBranch, {
					currentBranch = currentBranch,
					isDetached = isDetached,
					onTrackedBranch = onTrackedBranch,
					statusKind = overrides.statusKind,
					outOfSync = overrides.outOfSync,
					remoteChecked = true,
					behindCount = overrides.behindCount,
					commits = overrides.commits,
					localHash = shortLocalHash,
					remoteHash = shortRemoteHash,
					headHash = shortHeadHash,
				}))
			end

			noctalia.runAsync({ "git", "-C", repo.path, "rev-parse", "HEAD^{tree}", "FETCH_HEAD^{tree}" }, function(treeResult)
				if isStale() then
					return
				end
				if treeResult.exitCode == 0 then
					local headTree, fetchTree = string.match(treeResult.stdout or "", "^(%x+)[\r\n]+(%x+)")
					if headTree and headTree == fetchTree then
						finishCheckedOut({ statusKind = "synced", outOfSync = false })
						return
					end
				end

				noctalia.runAsync({
					"git",
					"-C",
					repo.path,
					"log",
					"--cherry-pick",
					"--right-only",
					"--no-merges",
					"--format=%H%x09%s",
					"HEAD...FETCH_HEAD",
				}, function(headLogResult)
					if isStale() then
						return
					end
					if headLogResult.exitCode ~= 0 then
						finishCheckedOut({
							statusKind = "behind",
							outOfSync = true,
							behindCount = #branchEntries,
							commits = previewSubjects(branchEntries),
						})
						return
					end

					local headMissingEntries = parseCommitEntries(headLogResult.stdout)
					local effectiveEntries = intersectCommitEntries(branchEntries, headMissingEntries)
					if #effectiveEntries == 0 then
						finishCheckedOut({ statusKind = "synced", outOfSync = false })
						return
					end

					finishCheckedOut({
						statusKind = "behind",
						outOfSync = true,
						behindCount = #effectiveEntries,
						commits = previewSubjects(effectiveEntries),
					})
				end)
			end)
		end

		local function checkRemoteStatus(trackedBranch, localHash, currentBranch, isDetached, headHash)
			local onTrackedBranch = (not isDetached) and (currentBranch == trackedBranch)
			local shortLocalHash = string.sub(localHash, 1, 7)
			local shortHeadHash = headHash ~= "" and string.sub(headHash, 1, 7) or ""

			local function finishWithTracked(overrides)
				finishRepo(makeRepoEntry(repo, trackedBranch, {
					currentBranch = currentBranch,
					isDetached = isDetached,
					onTrackedBranch = onTrackedBranch,
					statusKind = overrides.statusKind,
					outOfSync = overrides.outOfSync,
					remoteChecked = overrides.remoteChecked,
					behindCount = overrides.behindCount,
					commits = overrides.commits,
					localHash = shortLocalHash,
					remoteHash = overrides.remoteHash,
					headHash = shortHeadHash,
				}))
			end

			noctalia.runAsync(
				{ "git", "-C", repo.path, "ls-remote", repo.remote, "-h", "refs/heads/" .. trackedBranch },
				function(remoteResult)
					if isStale() then
						return
					end

					local remoteHash = remoteResult.exitCode == 0
							and string.match(remoteResult.stdout or "", "^(%x+)")
						or nil

					if not remoteHash or remoteHash == "" then
						finishWithTracked({
							statusKind = "synced",
							outOfSync = false,
							remoteChecked = remoteResult.exitCode == 0,
							remoteHash = shortLocalHash,
						})
						return
					end

					local shortRemoteHash = string.sub(remoteHash, 1, 7)

					if remoteHash == localHash then
						finishWithTracked({
							statusKind = "synced",
							outOfSync = false,
							remoteChecked = true,
							remoteHash = shortRemoteHash,
						})
						return
					end

					if not onTrackedBranch and headHash ~= "" and remoteHash == headHash then
						finishWithTracked({
							statusKind = "synced",
							outOfSync = false,
							remoteChecked = true,
							remoteHash = shortRemoteHash,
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
						trackedBranch,
					}, function(fetchResult)
						if isStale() then
							return
						end
						if fetchResult.exitCode ~= 0 then
							finishWithTracked({
								statusKind = "synced",
								outOfSync = false,
								remoteChecked = false,
								remoteHash = shortRemoteHash,
							})
							return
						end

						noctalia.runAsync({
							"git",
							"-C",
							repo.path,
							"log",
							"--format=%H%x09%s",
							"refs/heads/" .. trackedBranch .. "..FETCH_HEAD",
						}, function(logResult)
							if isStale() then
								return
							end
							if logResult.exitCode ~= 0 then
								finishWithTracked({
									statusKind = "synced",
									outOfSync = false,
									remoteChecked = false,
									remoteHash = shortRemoteHash,
								})
								return
							end

							local branchEntries = parseCommitEntries(logResult.stdout)
							if #branchEntries == 0 then
								finishWithTracked({
									statusKind = "synced",
									outOfSync = false,
									remoteChecked = true,
									remoteHash = shortRemoteHash,
								})
								return
							end

							if onTrackedBranch or headHash == "" then
								finishWithTracked({
									statusKind = "behind",
									outOfSync = true,
									remoteChecked = true,
									behindCount = #branchEntries,
									commits = previewSubjects(branchEntries),
									remoteHash = shortRemoteHash,
								})
								return
							end

							compareAgainstCheckedOutHead(
								trackedBranch,
								currentBranch,
								isDetached,
								onTrackedBranch,
								shortLocalHash,
								shortRemoteHash,
								shortHeadHash,
								branchEntries
							)
						end)
					end)
				end
			)
		end

		local function resolveTrackedBranch(currentBranch, isDetached, headHash)
			local shortHeadHash = headHash ~= "" and string.sub(headHash, 1, 7) or ""

			local function finishMissingBranch()
				finishRepo(makeRepoEntry(repo, repo.branch, {
					currentBranch = currentBranch,
					isDetached = isDetached,
					onTrackedBranch = (not isDetached) and (currentBranch == repo.branch),
					statusKind = headHash == "" and "no_commits" or "missing_branch",
					outOfSync = false,
					remoteChecked = false,
					headHash = shortHeadHash,
				}))
			end

			noctalia.runAsync(
				{ "git", "-C", repo.path, "rev-parse", "--verify", "--quiet", "refs/heads/" .. repo.branch },
				function(localResult)
					if isStale() then
						return
					end
					local localHash = localResult.exitCode == 0 and trim(localResult.stdout) or ""
					if localHash ~= "" then
						checkRemoteStatus(repo.branch, localHash, currentBranch, isDetached, headHash)
						return
					end

					if repo.branchExplicit then
						finishMissingBranch()
						return
					end

					noctalia.runAsync(
						{ "git", "-C", repo.path, "symbolic-ref", "--quiet", "refs/remotes/" .. repo.remote .. "/HEAD" },
						function(remoteHeadResult)
							if isStale() then
								return
							end
							local detectedBranch = remoteHeadResult.exitCode == 0
									and parseRemoteHeadBranch(repo.remote, remoteHeadResult.stdout)
								or nil
							if not detectedBranch or detectedBranch == repo.branch then
								finishMissingBranch()
								return
							end

							noctalia.runAsync(
								{
									"git",
									"-C",
									repo.path,
									"rev-parse",
									"--verify",
									"--quiet",
									"refs/heads/" .. detectedBranch,
								},
								function(detectedResult)
									if isStale() then
										return
									end
									local detectedLocalHash = detectedResult.exitCode == 0 and trim(detectedResult.stdout)
										or ""
									if detectedLocalHash ~= "" then
										checkRemoteStatus(
											detectedBranch,
											detectedLocalHash,
											currentBranch,
											isDetached,
											headHash
										)
										return
									end
									finishMissingBranch()
								end
							)
						end
					)
				end
			)
		end

		noctalia.runAsync({ "git", "-C", repo.path, "symbolic-ref", "--quiet", "--short", "HEAD" }, function(headRefResult)
			if isStale() then
				return
			end
			local currentBranch = headRefResult.exitCode == 0 and trim(headRefResult.stdout) or ""

			noctalia.runAsync({ "git", "-C", repo.path, "rev-parse", "--verify", "--quiet", "HEAD" }, function(headHashResult)
				if isStale() then
					return
				end
				local headHash = headHashResult.exitCode == 0 and trim(headHashResult.stdout) or ""
				local isDetached = currentBranch == "" and headHash ~= ""
				if currentBranch == "" and headHash == "" then
					finishRepo(makeRepoEntry(repo, repo.branch, {
						statusKind = "error",
						outOfSync = false,
						remoteChecked = false,
					}))
					return
				end

				resolveTrackedBranch(currentBranch, isDetached, headHash)
			end)
		end)
	end

	for _, repo in ipairs(settings.repos) do
		checkRepo(repo)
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
