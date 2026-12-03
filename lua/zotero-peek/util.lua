local M = {}

M.uv = vim.uv or vim.loop

function M.nn(v)
  if v == vim.NIL then
    return nil
  end
  return v
end

function M.stat(path)
  if not path then
    return nil
  end
  return M.uv.fs_stat(path)
end

function M.exists(path)
  return M.stat(path) ~= nil
end

function M.mtime(path)
  local st = M.stat(path)
  if not st then
    return nil
  end
  return st.mtime.sec * 1e9 + (st.mtime.nsec or 0), st.size
end

function M.read_file(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local data = fd:read("*a")
  fd:close()
  return data
end

function M.write_file(path, data)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = io.open(path, "wb")
  if not fd then
    return false
  end
  fd:write(data)
  fd:close()
  return true
end

function M.executable(cmd)
  return cmd and vim.fn.executable(cmd) == 1
end

function M.joinpath(...)
  return (table.concat({ ... }, "/"):gsub("//+", "/"))
end

function M.notify(msg, level)
  vim.notify("[zotero-peek] " .. msg, level or vim.log.levels.INFO)
end

--- Run a command asynchronously and call cb(ok, stdout, stderr).
--- Works on Neovim 0.9+ (uses jobstart). cb runs on the main loop.
---@param cmd string[]
---@param input string|nil text sent to stdin
---@param cb fun(ok: boolean, out: string, err: string)
function M.run(cmd, input, cb)
  local out, err = {}, {}
  local ok_start, job = pcall(vim.fn.jobstart, cmd, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data)
      out = data or {}
    end,
    on_stderr = function(_, data)
      err = data or {}
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        cb(code == 0, table.concat(out, "\n"), table.concat(err, "\n"))
      end)
    end,
  })
  if not ok_start or job <= 0 then
    vim.schedule(function()
      cb(false, "", "failed to start " .. tostring(cmd[1]))
    end)
    return
  end
  if input then
    vim.fn.chansend(job, input)
  end
  vim.fn.chanclose(job, "stdin")
end

--- Run a command synchronously. Returns ok, stdout.
function M.run_sync(cmd)
  local out = vim.fn.system(cmd)
  return vim.v.shell_error == 0, out
end

--- Open a path or URL with the system handler.
function M.open_external(target)
  if vim.ui and vim.ui.open then
    local ok = pcall(vim.ui.open, target)
    if ok then
      return
    end
  end
  local cmd
  if vim.fn.has("mac") == 1 then
    cmd = { "open", target }
  elseif vim.fn.has("win32") == 1 then
    cmd = { "cmd.exe", "/c", "start", "", target }
  else
    cmd = { "xdg-open", target }
  end
  vim.fn.jobstart(cmd, { detach = true })
end

return M
