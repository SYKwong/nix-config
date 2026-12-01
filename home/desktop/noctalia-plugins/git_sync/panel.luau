local isOpen = false
local busyRepos = {}

local function trim(text)
	if not text then
		return ""
	end
	return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

local function firstLine(text)
	local cleaned = trim(text)
	if cleaned == "" then
		return ""
	end
	return string.match(cleaned, "^([^\r\n]+)") or cleaned
end

local function triggerRefresh()
	local nonce = tonumber(noctalia.state.get("refresh_nonce")) or 0
	noctalia.state.set("refresh_nonce", nonce + 1)
end

local function dismissRepos(reposToDismiss)
	local targets = {}
	local hasTarget = false
	for _, repo in ipairs(reposToDismiss) do
		if repo.outOfSync and type(repo.remoteHash) == "string" and repo.remoteHash ~= "" then
			targets[repo.name] = repo.remoteHash
			hasTarget = true
		end
	end
	if not hasTarget then
		return
	end
	local existing = noctalia.state.get("dismiss_request")
	local previousNonce = type(existing) == "table" and tonumber(existing.nonce) or 0
	noctalia.state.set("dismiss_request", {
		nonce = previousNonce + 1,
		targets = targets,
	})
end

local function statusText(repo)
	if not repo.outOfSync then
		return "Up to date"
	end
	local baseStatus
	if repo.behindCount == 1 then
		baseStatus = "1 commit behind"
	elseif repo.behindCount > 1 then
		baseStatus = tostring(repo.behindCount) .. " commits behind"
	else
		baseStatus = "Update available (" .. repo.remoteHash .. ")"
	end
	if repo.dismissed then
		return baseStatus .. " (dismissed)"
	end
	return baseStatus
end

local renderPanel

local function runRepoUpdate(repo, updateCommands, closeOnCustom)
	if busyRepos[repo.name] then
		return
	end

	local customAction = type(updateCommands) == "table" and updateCommands[repo.name] or nil
	if customAction and customAction ~= "" then
		noctalia.runAsync(customAction)
		if closeOnCustom then
			panel.close()
		end
		return
	end

	busyRepos[repo.name] = true
	renderPanel()

	local function finishUpdate(result)
		busyRepos[repo.name] = nil
		if result.exitCode == 0 then
			noctalia.notify("Git Sync", "Updated " .. repo.name .. " (" .. repo.remoteHash .. ")")
		else
			local detail = firstLine(result.stderr)
			if detail == "" then
				detail = firstLine(result.stdout)
			end
			if detail ~= "" then
				noctalia.notify("Git Sync", "Failed to update " .. repo.name .. ": " .. detail)
			else
				noctalia.notify("Git Sync", "Failed to update " .. repo.name)
			end
		end
		triggerRefresh()
		renderPanel()
	end

	local repoRemote = repo.remote or "origin"
	local repoBranch = repo.branch or "main"

	noctalia.runAsync({ "git", "-C", repo.path, "rev-parse", "--abbrev-ref", "HEAD" }, function(headResult)
		if headResult.exitCode ~= 0 then
			finishUpdate(headResult)
			return
		end

		local currentBranch = trim(headResult.stdout)
		local gitArgs
		if currentBranch == repoBranch then
			gitArgs = {
				"git",
				"-C",
				repo.path,
				"-c",
				"core.hooksPath=/dev/null",
				"-c",
				"core.fsmonitor=false",
				"pull",
				"--ff-only",
				repoRemote,
				repoBranch,
			}
		else
			gitArgs = {
				"git",
				"-C",
				repo.path,
				"-c",
				"core.hooksPath=/dev/null",
				"-c",
				"core.fsmonitor=false",
				"fetch",
				repoRemote,
				repoBranch .. ":" .. repoBranch,
			}
		end

		noctalia.runAsync(gitArgs, finishUpdate)
	end)
end

renderPanel = function()
	if not isOpen then
		return
	end

	local allRepos = noctalia.state.get("repos") or {}
	local checking = noctalia.state.get("checking") == true
	local updateCommands = noctalia.getConfig("update_commands") or {}

	local activeOutOfSyncRepos = {}
	for _, repo in ipairs(allRepos) do
		if repo.outOfSync and not repo.dismissed then
			table.insert(activeOutOfSyncRepos, repo)
		end
	end

	local headerChildren = {
		ui.label({
			text = "Git Sync",
			fontSize = 16,
			fontWeight = "bold",
			color = "primary",
			textAlign = "start",
			flexGrow = 1,
		}),
	}

	if #activeOutOfSyncRepos > 0 then
		table.insert(
			headerChildren,
			ui.row({ align = "center", gap = 8 }, {
				ui.button({
					text = "Clear",
					variant = "ghost",
					controlSize = "sm",
					tooltip = "Dismiss current updates until newer remote commits arrive",
					onClick = function()
						dismissRepos(activeOutOfSyncRepos)
						panel.close()
					end,
				}),
				ui.button({
					text = "Update All",
					variant = "primary",
					controlSize = "sm",
					onClick = function()
						local launchedCustom = false
						for _, repo in ipairs(activeOutOfSyncRepos) do
							local hasCustom = type(updateCommands) == "table"
								and updateCommands[repo.name] ~= nil
								and updateCommands[repo.name] ~= ""
							if hasCustom then
								launchedCustom = true
							end
							runRepoUpdate(repo, updateCommands, false)
						end
						if launchedCustom then
							panel.close()
						end
					end,
				}),
			})
		)
	end

	local children = {
		ui.row({ align = "center", justify = "space_between", gap = 12 }, headerChildren),
		ui.separator({}),
	}

	if #allRepos == 0 then
		table.insert(
			children,
			ui.label({
				text = checking and "Checking repositories..." or "No repositories configured.",
				fontSize = 14,
				color = "on_surface_variant",
				textAlign = "start",
			})
		)
	else
		local repoRows = {}
		for _, repo in ipairs(allRepos) do
			local isBusy = busyRepos[repo.name] == true
			local isActiveOutOfSync = repo.outOfSync and not repo.dismissed
			local rightControl
			if isActiveOutOfSync then
				rightControl = ui.row({ align = "center", gap = 6 }, {
					ui.button({
						glyph = "close",
						variant = "ghost",
						controlSize = "sm",
						tooltip = "Dismiss until next commit",
						enabled = not isBusy,
						onClick = function()
							dismissRepos({ repo })
							if #activeOutOfSyncRepos <= 1 then
								panel.close()
							end
						end,
					}),
					ui.button({
						text = isBusy and "Updating..." or "Update",
						variant = "primary",
						controlSize = "sm",
						enabled = not isBusy,
						onClick = function()
							runRepoUpdate(repo, updateCommands, true)
						end,
					}),
				})
			elseif repo.outOfSync then
				rightControl = ui.button({
					text = isBusy and "Updating..." or "Update",
					variant = "outline",
					controlSize = "sm",
					enabled = not isBusy,
					onClick = function()
						runRepoUpdate(repo, updateCommands, true)
					end,
				})
			else
				rightControl = ui.glyph({
					name = "check",
					size = 16,
					color = "primary",
				})
			end

			local cardChildren = {
				ui.row({ align = "center", justify = "space_between", gap = 12 }, {
					ui.column({ gap = 2, flexGrow = 1, align = "start" }, {
						ui.row({ align = "center", gap = 8 }, {
							ui.label({
								text = repo.name,
								fontSize = 14,
								fontWeight = "semibold",
								textAlign = "start",
							}),
							ui.label({
								text = statusText(repo),
								fontSize = 13,
								color = isActiveOutOfSync and "primary" or "on_surface_variant",
								textAlign = "start",
							}),
						}),
						ui.label({
							text = repo.displayPath .. " • " .. (repo.remote or "origin") .. "/" .. (repo.branch or "main"),
							fontSize = 12,
							color = "on_surface_variant",
							textAlign = "start",
						}),
					}),
					rightControl,
				}),
			}

			if repo.outOfSync and type(repo.commits) == "table" and #repo.commits > 0 then
				local commitNodes = {}
				for _, subject in ipairs(repo.commits) do
					table.insert(
						commitNodes,
						ui.label({
							text = "• " .. subject,
							fontSize = 13,
							maxLines = 1,
							color = "on_surface_variant",
							textAlign = "start",
						})
					)
				end
				if repo.behindCount > #repo.commits then
					table.insert(
						commitNodes,
						ui.label({
							text = "+ " .. tostring(repo.behindCount - #repo.commits) .. " more",
							fontSize = 12,
							color = "on_surface_variant",
							textAlign = "start",
						})
					)
				end
				table.insert(cardChildren, ui.column({ gap = 2, align = "start" }, commitNodes))
			end

			table.insert(
				repoRows,
				ui.column({
					key = "repo-" .. repo.name,
					gap = 8,
					paddingH = 12,
					paddingV = 10,
					radius = 10,
					fill = "surface_container_high",
				}, cardChildren)
			)
		end

		table.insert(children, ui.scroll({ flexGrow = 1, gap = 10 }, repoRows))
	end

	panel.render(ui.column({ gap = 12, flexGrow = 1 }, children))
end

noctalia.state.watch("repos", function()
	renderPanel()
end)

noctalia.state.watch("checking", function()
	renderPanel()
end)

function onOpen()
	isOpen = true
	renderPanel()
end

function onClose()
	isOpen = false
end
