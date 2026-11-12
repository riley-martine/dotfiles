require("hs.ipc")
hs.autoLaunch(true)
hs.dockIcon(false)

-- Evoke. Hold Right Option: Wispr Flow (also bound to Right Option as push-to-talk)
-- pastes the transcript into a small box here, which then starts a new
-- `claude` session in iTerm with it as the prompt.
-- Enter submits typed text, Escape cancels.

local RIGHT_ALT = 61
-- Shorter holds are Option taps or chords, not dictation.
local MIN_HOLD = 0.3
local SETTLE = 1.0
local TIMEOUT = 10
local CLAUDE_CWD = "~/dev"
local WISPR_DB = os.getenv("HOME") .. "/Library/Application Support/Wispr Flow/flow.sqlite"
local W, H = 664, 260

local html = [[
<style>
  :root { --ink: #0c0a0e; --line: rgba(255,255,255,.07); --text: #eee8f2; --dim: #7d7486;
    --ember: #e23a4e; --ember-glow: rgba(226,58,78,.45); }
  html, body { margin: 0; height: 100%; background: transparent; }
  body { display: grid; place-items: center; color: var(--text);
    font: 15px/1.45 -apple-system, "SF Pro Text", sans-serif; -webkit-font-smoothing: antialiased; }
  /* The margin around .panel must hold the whole shadow; the window clips anything past it. */
  .panel { box-sizing: border-box; width: calc(100% - 112px); height: calc(100% - 112px);
    display: flex; gap: 18px; padding: 18px 22px 14px 18px; border-radius: 20px;
    border: 1px solid var(--line);
    background:
      radial-gradient(90% 120% at 0% 50%, rgba(226,58,78,.13), transparent 60%),
      linear-gradient(180deg, #151218, var(--ink));
    box-shadow: 0 14px 34px rgba(0,0,0,.5), 0 2px 8px rgba(0,0,0,.35),
      inset 0 1px 0 rgba(255,255,255,.05);
    animation: rise .14s ease-out; }
  @keyframes rise { from { opacity: 0; transform: translateY(6px) scale(.985); } }

  .sigil { flex: none; width: 52px; height: 52px; align-self: center; overflow: visible; }
  .ring { transform-origin: 50% 50%; animation: turn 14s linear infinite; }
  .ring circle, .ring line { stroke: var(--ember); stroke-width: 1; fill: none; opacity: .55; }
  .core { fill: var(--ember); transform-origin: 50% 50%;
    filter: drop-shadow(0 0 6px var(--ember-glow)); animation: breathe 1.1s ease-in-out infinite; }
  @keyframes turn { to { transform: rotate(360deg); } }
  @keyframes breathe { 50% { transform: scale(.55); opacity: .6; } }
  [data-state="transcribing"] .ring { animation-duration: 3s; }
  [data-state="transcribing"] .core { animation-duration: .5s; }
  [data-state="sending"] .core { animation: none; transform: scale(1.15); }

  .body { flex: 1; display: flex; flex-direction: column; min-width: 0; }
  header { display: flex; justify-content: space-between; align-items: baseline;
    font-size: 11px; letter-spacing: .18em; text-transform: lowercase; }
  .name { color: var(--text); opacity: .9; }
  .state { color: var(--ember); }
  textarea { flex: 1; margin-top: 6px; padding: 0; background: transparent; color: inherit;
    border: 0; outline: none; resize: none; font: inherit; font-size: 17px; caret-color: var(--ember); }
  textarea::placeholder { color: var(--dim); }
  footer { font-size: 11px; color: var(--dim); letter-spacing: .04em; }
  kbd { font: inherit; color: var(--text); opacity: .7; }
  @media (prefers-reduced-motion: reduce) { * { animation: none !important; } }
</style>
<div class="panel" data-state="listening">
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
    <header><span class="name">claude</span><span class="state" id="s">listening</span></header>
    <textarea id="t" placeholder="speak, or type…"></textarea>
    <footer><kbd>⏎</kbd> send · <kbd>esc</kbd> dismiss</footer>
  </div>
</div>
<script>
  const t = document.getElementById('t');
  const panel = document.querySelector('.panel');
  function setState(s) { panel.dataset.state = s; document.getElementById('s').textContent = s; }
  function reset() {
    t.value = '';
    setState('listening');
    panel.style.animation = 'none';
    void panel.offsetWidth;
    panel.style.animation = '';
  }
  const post = (type) => webkit.messageHandlers.voice.postMessage({ type, text: t.value });
  t.addEventListener('input', () => post('input'));
  t.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); post('submit'); }
    if (e.key === 'Escape') post('cancel');
  });
</script>
]]

-- idle → holding (shown; focused once held MIN_HOLD) → waiting (for Wispr's paste) → idle
-- Wispr picks its paste target around key release, so focus must move before then.
local state = "idle"
local prevApp, pressedAt, focusTimer, settleTimer, timeoutTimer, emptyPoll

local voice = hs.webview.usercontent.new("voice")
local sink = hs.webview.new({ x = 0, y = 0, w = W, h = H }, {}, voice)
  :windowStyle({ "borderless" })
  :transparent(true)
  :shadow(false)
  :allowTextEntry(true)
  :level(hs.drawing.windowLevels.modalPanel)
  :behavior(hs.drawing.windowBehaviors.canJoinAllSpaces | hs.drawing.windowBehaviors.fullScreenAuxiliary)
  :html(html)

local function js(code) sink:evaluateJavaScript(code) end

local function hideSink()
  for _, t in ipairs({ focusTimer, settleTimer, timeoutTimer, emptyPoll }) do
    if t then t:stop() end
  end
  focusTimer, settleTimer, timeoutTimer, emptyPoll = nil, nil, nil, nil
  state = "idle"
  sink:hide()
end

local function cancel()
  hideSink()
  if prevApp then prevApp:activate() end
end

local function launchClaude(text)
  local path = os.tmpname()
  local f = io.open(path, "w")
  f:write(text)
  f:close()
  -- fish -c is a non-login shell, so config.fish doesn't start tmux.
  local cmd = string.format(
    '/opt/homebrew/bin/fish -c \\"cd %s; set p (string collect < %s); command rm %s; exec claude $p\\"',
    CLAUDE_CWD, path, path)
  hs.osascript.applescript(string.format([[
    tell application "iTerm"
      create window with default profile command "%s"
      activate
    end tell
  ]], cmd))
end

local function submit(text)
  if state ~= "waiting" then return end
  hideSink()
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    if prevApp then prevApp:activate() end
    return
  end
  launchClaude(text)
end

voice:setCallback(function(msg)
  local body = msg.body
  if state ~= "waiting" then return end
  if body.type == "cancel" then return cancel() end
  if body.type == "submit" then return submit(body.text) end
  js("setState('sending')")
  for _, t in ipairs({ timeoutTimer, emptyPoll, settleTimer }) do
    if t then t:stop() end
  end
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

local function press()
  state = "holding"
  pressedAt = hs.timer.secondsSinceEpoch()
  prevApp = hs.application.frontmostApplication()
  local screen = hs.screen.mainScreen():frame()
  sink:frame({ x = screen.x + (screen.w - W) / 2, y = screen.y + screen.h * 0.18 - 56, w = W, h = H })
  js("reset()")
  sink:show()
  focusTimer = hs.timer.doAfter(MIN_HOLD, function()
    focusTimer = nil
    hs.focus()
    sink:hswindow():focus()
    js("t.focus()")
  end)
end

local function release()
  if focusTimer then return hideSink() end
  state = "waiting"
  js("setState('transcribing')")
  timeoutTimer = hs.timer.doAfter(TIMEOUT, cancel)
  emptyPoll = hs.timer.doEvery(0.15, function()
    if wisprGotNothing() then cancel() end
  end)
end

local function onlyRightAlt(flags)
  return flags.alt and not (flags.cmd or flags.ctrl or flags.shift or flags.fn)
end

voiceTaps = {
  hs.eventtap.new({ hs.eventtap.event.types.flagsChanged }, function(e)
    if e:getKeyCode() ~= RIGHT_ALT then return false end
    if onlyRightAlt(e:getFlags()) then
      if state == "idle" then press() end
    elseif state == "holding" then
      release()
    end
    return false
  end),
  hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function()
    if focusTimer then hideSink() end
    return false
  end),
}
for _, tap in ipairs(voiceTaps) do tap:start() end
