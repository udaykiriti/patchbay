-- Live playback: feeds a player subprocess through a pipe and swaps in saved changes.
local ffi = require("ffi")
local Engine = require("engine")
local C = ffi.C

-- Linux only: the constants below are the x86-64 / arm64 ones.
ffi.cdef [[
typedef struct { unsigned long bits[16]; } sigset_t;
struct timespec { long sec, nsec; };
struct pollfd { int fd; short events, revents; };
int sigemptyset(sigset_t *); int sigaddset(sigset_t *, int);
int sigprocmask(int, const sigset_t *, sigset_t *);
int sigtimedwait(const sigset_t *, void *, const struct timespec *);
void (*signal(int, void (*)(int)))(int);
int pipe2(int *, int); int dup2(int, int); int close(int); int fcntl(int, int, ...);
long write(int, const void *, size_t); int poll(struct pollfd *, unsigned long, int);
int fork(void); int execvp(const char *, char *const *); void _exit(int);
int setpgid(int, int); int prctl(int, ...); int kill(int, int); int waitpid(int, int *, int);
]]
local SIGHUP, SIGINT, SIGKILL, SIGPIPE, SIGTERM = 1, 2, 9, 13, 15
local SIG_BLOCK, SIG_SETMASK = 0, 2
local SIG_DFL, SIG_IGN = ffi.cast("void (*)(int)", 0), ffi.cast("void (*)(int)", 1)
local O_CLOEXEC, O_NONBLOCK, F_SETFL, F_SETPIPE_SZ = 0x80000, 0x800, 4, 1031
local POLLOUT, EAGAIN, EINTR, WNOHANG, PR_SET_PDEATHSIG = 4, 11, 4, 1, 1

local BUFFER = 32768 -- pipe bytes, 0.34 s: covers a slow song load, and is the added latency
local CHECK_EVERY = 5 -- blocks between looks at the song file, about 50 ms

local RATE = tostring(Engine.RATE)
local PLAYERS = {
  {"pw-cat", "--playback", "--raw", "--format", "s16", "--rate", RATE, "--channels", "1", "-"},
  {"aplay", "-q", "-t", "raw", "-f", "S16_LE", "-r", RATE, "-c", "1", "--buffer-time=200000"},
}

local function log(...) io.stderr:write("patchbay: ", string.format(...), "\n") end

local function spawn(command, old_mask)
  local argv = ffi.new("const char *[?]", #command + 1)
  for i, word in ipairs(command) do argv[i - 1] = word end
  local fds = ffi.new("int[2]")
  if C.pipe2(fds, O_CLOEXEC) ~= 0 then error("cannot create a pipe") end
  local pid = C.fork()
  if pid < 0 then error("cannot start a player process") end
  if pid == 0 then
    C.prctl(PR_SET_PDEATHSIG, ffi.new("unsigned long", SIGKILL)) -- not left behind even by kill -9
    C.setpgid(0, 0) -- Ctrl+C goes to us only, and we stop the player
    C.signal(SIGPIPE, SIG_DFL)
    C.sigprocmask(SIG_SETMASK, old_mask, nil)
    C.dup2(fds[0], 0)
    C.execvp(argv[0], ffi.cast("char *const *", argv))
    C._exit(127)
  end
  C.close(fds[0])
  C.fcntl(fds[1], F_SETPIPE_SZ, ffi.new("int", BUFFER))
  C.fcntl(fds[1], F_SETFL, ffi.new("int", O_NONBLOCK))
  return {pid = pid, fd = fds[1], name = command[1]}
end

local function stop(player)
  C.close(player.fd)
  C.kill(player.pid, SIGTERM)
  for _ = 1, 50 do
    if C.waitpid(player.pid, nil, WNOHANG) ~= 0 then return end
    C.poll(nil, 0, 10)
  end
  C.kill(player.pid, SIGKILL)
  C.waitpid(player.pid, nil, 0)
end

-- Plays until Ctrl+C. Returns the process exit code.
local function live(path, song, changed)
  -- Signals stay blocked and are polled, because a Lua callback from a signal handler is not safe.
  local stops, old_mask = ffi.new("sigset_t"), ffi.new("sigset_t")
  C.sigemptyset(stops)
  for _, s in ipairs {SIGINT, SIGTERM, SIGHUP} do C.sigaddset(stops, s) end
  C.sigprocmask(SIG_BLOCK, stops, old_mask)
  C.signal(SIGPIPE, SIG_IGN)

  local engine = Engine.new(song)
  local samples, bytes = ffi.new("int16_t[?]", Engine.BLOCK), Engine.BLOCK * 2
  local now, pollfd = ffi.new("struct timespec"), ffi.new("struct pollfd")
  local which, blocks, ready = 1, 0, false
  local player = spawn(PLAYERS[which], old_mask)
  log("playing %s; save it to change the sound, Ctrl+C stops", path)

  while C.sigtimedwait(stops, nil, now) < 0 do
    if not ready then
      if blocks % CHECK_EVERY == 0 then
        local new, err = changed()
        if new then
          engine:swap(new)
          log("loaded, starts at bar %d", engine.bar + 2)
        elseif err then
          log("%s\n  still playing the last good version", err)
        end
      end
      engine:render(samples, Engine.BLOCK)
      blocks, ready = blocks + 1, true
    end
    pollfd.fd, pollfd.events = player.fd, POLLOUT
    if C.poll(pollfd, 1, 100) > 0 then
      -- A block is below PIPE_BUF, so it is written whole or not at all.
      if C.write(player.fd, samples, bytes) == bytes then
        ready = false
      elseif ffi.errno() ~= EAGAIN and ffi.errno() ~= EINTR then
        stop(player)
        which = which + 1
        if not PLAYERS[which] then
          log("no working player: tried pw-cat and aplay")
          return 1
        end
        log("%s is missing or stopped, trying %s", player.name, PLAYERS[which][1])
        player = spawn(PLAYERS[which], old_mask)
      end
    end
  end
  stop(player)
  log("stopped")
  return 0
end

return live
