require("hs.ipc")
hs.autoLaunch(true)
hs.dockIcon(false)

-- Evoke. Hold a key, speak, release: Wispr Flow (with both keys bound as
-- push-to-talk) pastes the transcript into a panel here.
--   Right Option: new interactive `claude` session in iTerm.
--   Right Command + Right Option: brief mode, a quick `claude -p` answered in
--                  the panel; Enter on the answer continues it in iTerm.
-- Enter submits typed text, Escape cancels.

-- Device-dependent bits in CGEvent flags; plain flags don't say which side.
local RIGHT_ALT, RIGHT_CMD, LEFT_ALT, LEFT_CMD = 0x40, 0x10, 0x20, 0x08
-- Shorter holds are modifier taps or chords, not dictation.
local MIN_HOLD = 0.3
local SETTLE = 1.0
local TIMEOUT = 10
local W, H = 664, 260
local FISH = "/opt/homebrew/bin/fish"
local CLAUDE_CWD = "~/dev"
local WISPR_DB = os.getenv("HOME") .. "/Library/Application Support/Wispr Flow/flow.sqlite"
-- Brief mode skips user settings, CLAUDE.md, memory, hooks and MCP servers
-- (45k → 7k tokens of context), so the prompt carries the few facts it needs.
local BRIEF_PROMPT =
  "You answer quick questions in a small overlay panel the user glances at. Plain text, no markdown, " ..
  "at most three short sentences; end with a kaomoji. The user lives in Denver, Colorado. It is now %s. " ..
  "To control the running mpv, use `mpvctl <command> [args...]` (mpv JSON IPC commands, e.g. " ..
  "`mpvctl cycle pause`, `mpvctl get_property media-title`, `mpvctl seek -10`)."
local BRIEF_ARGS = {
  "--model", "sonnet", "--effort", "low",
  "--output-format", "stream-json", "--verbose",
  "--setting-sources", "local", "--strict-mcp-config", "--disable-slash-commands",
  "--tools", "WebSearch", "WebFetch", "Bash",
  "--allowedTools", "WebSearch", "WebFetch", "Bash(mpvctl *)",
}
local TOOL_VERBS = { WebSearch = "searching", WebFetch = "reading", Bash = "running" }

local html = [[
<style>
  :root { --ink: #0c0a0e; --line: rgba(255,255,255,.07); --text: #eee8f2; --dim: #7d7486;
    --ember: #e23a4e; --ember-glow: rgba(226,58,78,.45); }
  html, body { margin: 0; background: transparent; }
  /* The padding around .panel must hold the whole shadow; the window clips anything past it. */
  body { padding: 56px; color: var(--text);
    font: 15px/1.45 -apple-system, "SF Pro Text", sans-serif; -webkit-font-smoothing: antialiased; }
  .panel { box-sizing: border-box; min-height: 148px; max-height: calc(100vh - 112px);
    display: flex; gap: 18px; padding: 18px 22px 14px 18px; border-radius: 20px;
    border: 1px solid var(--line);
    background:
      radial-gradient(90% 120% at 0% 50%, rgba(226,58,78,.13), transparent 60%),
      linear-gradient(180deg, #151218, var(--ink));
    box-shadow: 0 14px 34px rgba(0,0,0,.5), 0 2px 8px rgba(0,0,0,.35),
      inset 0 1px 0 rgba(255,255,255,.05);
    animation: rise .14s ease-out; }
  @keyframes rise { from { opacity: 0; transform: translateY(6px) scale(.985); } }

  .sigil { flex: none; width: 52px; height: 52px; margin-top: 31px; overflow: visible; }
  .ring { transform-origin: 50% 50%; animation: turn 14s linear infinite; }
  .ring circle, .ring line { stroke: var(--ember); stroke-width: 1; fill: none; opacity: .55; }
  .core { fill: var(--ember); transform-origin: 50% 50%;
    filter: drop-shadow(0 0 6px var(--ember-glow)); animation: breathe 1.1s ease-in-out infinite; }
  @keyframes turn { to { transform: rotate(360deg); } }
  @keyframes breathe { 50% { transform: scale(.55); opacity: .6; } }
  [data-look="busy"] .ring { animation-duration: 3s; }
  [data-look="busy"] .core { animation-duration: .5s; }
  [data-look="still"] .core { animation: none; transform: scale(1.15); }
  [data-look="done"] .ring { animation-duration: 40s; }
  [data-look="done"] .core { animation: none; opacity: .75; }

  .body { flex: 1; display: flex; flex-direction: column; min-width: 0; }
  header { display: flex; justify-content: space-between; align-items: baseline;
    font-size: 11px; letter-spacing: .18em; text-transform: lowercase; }
  .name { color: var(--text); opacity: .9; }
  .state { color: var(--ember); }
  textarea { height: 76px; margin-top: 6px; padding: 0; background: transparent; color: inherit;
    border: 0; outline: none; resize: none; font: inherit; font-size: 17px; caret-color: var(--ember); }
  textarea::placeholder { color: var(--dim); }
  .q { margin-top: 6px; color: var(--dim); font-size: 13px; }
  .a { flex: 1 1 auto; min-height: 0; overflow-y: auto; margin: 8px 0 12px;
    font-size: 16px; white-space: pre-wrap; overflow-wrap: anywhere; }
  footer { margin-top: auto; font-size: 11px; color: var(--dim); letter-spacing: .04em; }
  kbd { font: inherit; color: var(--text); opacity: .7; }
  @media (prefers-reduced-motion: reduce) { * { animation: none !important; } }
</style>
<div class="panel" data-look="listening">
  <svg class="sigil" viewBox="0 0 52 52" aria-hidden="true">
    <g class="ring">
      <circle cx="26" cy="26" r="23"/>
      <circle cx="26" cy="26" r="17" stroke-dasharray="2 5"/>
      <line x1="26" y1="0" x2="26" y2="7"/><line x1="26" y1="45" x2="26" y2="52"/>
      <line x1="0" y1="26" x2="7" y2="26"/><line x1="45" y1="26" x2="52" y2="26"/>
    </g>
    <circle class="core" cx="26" cy="26" r="6"/>
  </svg>
  <div class="body">
    <header><span class="name" id="n">claude</span><span class="state" id="s">listening</span></header>
    <textarea id="t" placeholder="speak, or type…"></textarea>
    <div class="q" id="q" hidden></div>
    <div class="a" id="a" hidden></div>
    <footer id="f"></footer>
  </div>
</div>
<script>
  const $ = (id) => document.getElementById(id);
  const t = $('t'), q = $('q'), a = $('a');
  const panel = document.querySelector('.panel');
  const FOOTERS = {
    send: '<kbd>⏎</kbd> send · <kbd>esc</kbd> dismiss',
    cancel: '<kbd>esc</kbd> cancel',
    resume: '<kbd>⏎</kbd> continue in terminal · <kbd>esc</kbd> dismiss',
    dismiss: '<kbd>esc</kbd> dismiss',
  };
  let answered = false;
  const post = (type, extra) =>
    webkit.messageHandlers.voice.postMessage(Object.assign({ type, text: t.value }, extra));
  function setState(label, look) { $('s').textContent = label; panel.dataset.look = look; }
  function fit() {
    requestAnimationFrame(() => {
      const natural = panel.offsetHeight - a.clientHeight + a.scrollHeight;
      post('size', { h: natural + 112 });
    });
  }
  function setName(name) { $('n').textContent = name; }
  function reset(name) {
    answered = false;
    $('n').textContent = name;
    t.value = ''; t.hidden = false; q.hidden = true; a.hidden = true;
    $('f').innerHTML = FOOTERS.send;
    setState('listening', 'listening');
    panel.style.animation = 'none';
    void panel.offsetWidth;
    panel.style.animation = '';
  }
  function showQuestion(text) {
    t.hidden = true;
    q.textContent = text; q.hidden = false;
    $('f').innerHTML = FOOTERS.cancel;
    fit();
  }
  function showAnswer(text, footer) {
    answered = true;
    a.textContent = text; a.hidden = false; a.scrollTop = 0;
    $('f').innerHTML = FOOTERS[footer];
    fit();
  }
  t.addEventListener('input', () => post('input'));
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      post(answered ? 'resume' : 'submit');
    }
    if (e.key === 'Escape') post('cancel');
  });
  window.addEventListener('blur', () => post('blur'));
</script>
]]

-- idle → holding (shown, focused) → waiting (for Wispr's paste)
--   session: → idle, iTerm opened
--   brief:   → thinking → answered → idle
-- Wispr records the focused element a moment into the hold and reactivates it to
-- paste, so the panel takes focus as soon as the key goes down.
local state = "idle"
local mode, prevApp, pressedAt, briefTask, briefSession
local settleTimer, timeoutTimer, emptyPoll

local voice = hs.webview.usercontent.new("voice")
local sink = hs.webview.new({ x = 0, y = 0, w = W, h = H }, {}, voice)
  :windowStyle({ "borderless" })
  :transparent(true)
  :shadow(false)
  :allowTextEntry(true)
  :level(hs.drawing.windowLevels.modalPanel)
  :behavior(hs.drawing.windowBehaviors.canJoinAllSpaces | hs.drawing.windowBehaviors.fullScreenAuxiliary)
  :html(html)

local function stop(...)
  for i = 1, select("#", ...) do
    local t = select(i, ...)
    if t then t:stop() end
  end
end

local function js(fn, ...)
  local args = {}
  for i, v in ipairs({ ... }) do args[i] = hs.json.encode({ v }):sub(2, -2) end
  sink:evaluateJavaScript(fn .. "(" .. table.concat(args, ",") .. ")")
end

local function hideSink()
  stop(settleTimer, timeoutTimer, emptyPoll)
  settleTimer, timeoutTimer, emptyPoll = nil, nil, nil
  if briefTask and briefTask:isRunning() then briefTask:terminate() end
  briefTask = nil
  state = "idle"
  sink:hide()
end

local function cancel()
  hideSink()
  if prevApp then prevApp:activate() end
end

local function resize(h)
  local f = sink:frame()
  local screen = hs.screen.mainScreen():frame()
  sink:frame({ x = f.x, y = f.y, w = W, h = math.max(H, math.min(h, screen.h * 0.7)) })
end

-- fish -c is a non-login shell, so config.fish doesn't start tmux.
-- The script must not contain double quotes or backslashes.
local function openInTerm(script)
  hs.osascript.applescript(string.format([[
    tell application "iTerm"
      create window with default profile command "%s -c \"cd %s; %s\""
      activate
    end tell
  ]], FISH, CLAUDE_CWD, script))
end

local function launchSession(text)
  local path = os.tmpname()
  local f = io.open(path, "w")
  f:write(text)
  f:close()
  openInTerm(string.format("set p (string collect < %s); command rm %s; exec claude $p", path, path))
end

local function finishBrief(text, footer)
  state = "answered"
  js("setState", footer == "resume" and "answered" or "failed", "done")
  js("showAnswer", text, footer)
end

local function onBriefEvent(line)
  local ok, ev = pcall(hs.json.decode, line)
  if not ok or type(ev) ~= "table" or state ~= "thinking" then return end
  if ev.type == "assistant" then
    for _, c in ipairs(ev.message and ev.message.content or {}) do
      if c.type == "tool_use" then js("setState", TOOL_VERBS[c.name] or "working", "busy") end
    end
  elseif ev.type == "result" then
    briefSession = ev.session_id
    local resumable = briefSession and briefSession:match("^[%w%-]+$")
    finishBrief(ev.result or "(no answer)", resumable and "resume" or "dismiss")
  end
end

local function startBrief(text)
  state = "thinking"
  briefSession = nil
  js("setState", "thinking", "busy")
  js("showQuestion", text)
  local buf = ""
  local function feed(chunk)
    buf = buf .. (chunk or "")
    for line in buf:gmatch("([^\n]*)\n") do onBriefEvent(line) end
    buf = buf:match("[^\n]*$")
  end
  local args = { "-c", string.format("cd %s; exec claude -p $argv[2..-1] -- $argv[1] < /dev/null", CLAUDE_CWD), text }
  for _, a in ipairs(BRIEF_ARGS) do args[#args + 1] = a end
  args[#args + 1] = "--system-prompt"
  args[#args + 1] = string.format(BRIEF_PROMPT, os.date("%A %Y-%m-%d %H:%M %Z"))
  local task
  task = hs.task.new(FISH, function(code, out, err)
    if task ~= briefTask then return end
    feed(out)
    onBriefEvent(buf)
    briefTask = nil
    if state == "thinking" then
      local msg = (err or ""):gsub("%s+$", "")
      finishBrief(msg ~= "" and msg or ("claude exited with code " .. code), "dismiss")
    end
  end, function(_, out)
    if task == briefTask then feed(out) end
    return true
  end, args)
  briefTask = task
  task:start()
end

local function submit(text)
  if state ~= "waiting" then return end
  stop(settleTimer, timeoutTimer, emptyPoll)
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return cancel() end
  if mode == "brief" then return startBrief(text) end
  hideSink()
  launchSession(text)
end

voice:setCallback(function(msg)
  local body = msg.body
  if body.type == "size" then return resize(body.h) end
  if state == "idle" then return end
  if body.type == "cancel" then return cancel() end
  -- Clicking elsewhere dismisses a brief answer, without stealing focus back.
  if body.type == "blur" then
    if state == "thinking" or state == "answered" then hideSink() end
    return
  end
  if body.type == "resume" then
    if state == "answered" and briefSession then
      hideSink()
      openInTerm("exec claude --resume " .. briefSession)
    end
    return
  end
  if state ~= "waiting" then return end
  if body.type == "submit" then return submit(body.text) end
  js("setState", "sending", "still")
  stop(timeoutTimer, emptyPoll, settleTimer)
  settleTimer = hs.timer.doAfter(SETTLE, function() submit(body.text) end)
end)

-- Wispr logs each dictation to History once finished; one with no words means
-- nothing will be pasted. Rows still in flight have a NULL status.
local function wisprGotNothing()
  local db = hs.sqlite3.open(WISPR_DB, hs.sqlite3.OPEN_READONLY)
  if not db then return false end
  local since = os.date("!%Y-%m-%d %H:%M:%S", math.floor(pressedAt) - 1)
  local empty = false
  for words in db:urows(string.format(
      "select coalesce(numWords, 0) from History where timestamp >= '%s' and status is not null " ..
      "order by timestamp desc limit 1", since)) do
    empty = words == 0
  end
  db:close()
  return empty
end

local function press(m)
  if state ~= "idle" then hideSink() end
  state = "holding"
  mode = m
  pressedAt = hs.timer.secondsSinceEpoch()
  local front = hs.application.frontmostApplication()
  if front:bundleID() ~= hs.processInfo.bundleID then prevApp = front end
  local screen = hs.screen.mainScreen():frame()
  sink:frame({ x = screen.x + (screen.w - W) / 2, y = screen.y + screen.h * 0.18 - 56, w = W, h = H })
  js("reset", mode == "brief" and "claude · brief" or "claude")
  sink:show()
  hs.focus()
  sink:hswindow():focus()
  sink:evaluateJavaScript("t.focus()")
end

local function release()
  if hs.timer.secondsSinceEpoch() - pressedAt < MIN_HOLD then return cancel() end
  state = "waiting"
  js("setState", "transcribing", "busy")
  timeoutTimer = hs.timer.doAfter(TIMEOUT, cancel)
  emptyPoll = hs.timer.doEvery(0.15, function()
    if wisprGotNothing() then cancel() end
  end)
end

-- Right Option alone → session; with Right Command → brief; anything else → nil.
local function chordMode(e)
  local f = e:getFlags()
  if f.ctrl or f.shift or f.fn then return nil end
  local raw = e:getRawEventData().CGEventData.flags
  if raw & RIGHT_ALT == 0 or raw & (LEFT_ALT | LEFT_CMD) ~= 0 then return nil end
  return raw & RIGHT_CMD ~= 0 and "brief" or "session"
end

voiceTaps = {
  hs.eventtap.new({ hs.eventtap.event.types.flagsChanged }, function(e)
    local raw = e:getRawEventData().CGEventData.flags
    local m = chordMode(e)
    if state == "holding" then
      if raw & RIGHT_ALT == 0 then
        release()
      elseif m == "brief" and mode ~= "brief" then
        mode = "brief"
        js("setName", "claude · brief")
      end
    elseif state ~= "waiting" and m then
      press(m)
    end
    return false
  end),
  -- Any other key during a hold means a chord, not dictation; Wispr cancels too.
  -- The panel has focus by then, so hand focus back and replay the key there.
  hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(e)
    if state ~= "holding" then return false end
    cancel()
    local replay = e:copy()
    hs.timer.doAfter(0.08, function() replay:post() end)
    return true
  end),
}
for _, tap in ipairs(voiceTaps) do tap:start() end
