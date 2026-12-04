-- Open a command in a new iTerm2 split pane next to the session running Neovim.
-- osascript iterm2-split.applescript CMD SESSION_UUID DIRECTION OLD_PANE_UUID
--   DIRECTION: "vertically" (pane to the right) or "horizontally" (pane below)
--   OLD_PANE_UUID: a pane opened earlier by zotero-peek, closed first ("" = none)
-- Prints the unique id of the new pane.
on run argv
	set cmd to item 1 of argv
	set sid to item 2 of argv
	set dir to item 3 of argv
	set oldid to item 4 of argv
	tell application "iTerm2"
		set target to missing value
		repeat with w in windows
			repeat with t in tabs of w
				repeat with s in sessions of t
					if oldid is not "" and (unique id of s) is oldid then
						try
							close s
						end try
					else if (unique id of s) is sid then
						set target to s
					end if
				end repeat
			end repeat
		end repeat
		if target is missing value then set target to current session of current window
		tell target
			if dir is "horizontally" then
				set newSession to (split horizontally with default profile)
			else
				set newSession to (split vertically with default profile)
			end if
		end tell
		-- typed into the user's login shell, so Homebrew's PATH applies
		tell newSession to write text cmd
		return unique id of newSession
	end tell
end run
