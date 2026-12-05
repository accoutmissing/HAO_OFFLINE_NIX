-- hao/ai-agent : bar widget
-- 默认 Agent 名称 + 窗口开关事件驱动高亮（不走轮询），左键呼出/收起，右键切换默认。
-- 依据 noctalia v5.6.0 文档：barWidget.*（entries.mdx）、compositor.subscribe（runtime-api.mdx，
-- plugin API 54）、runAsync(argv, cb)、getColor 角色名（entries.mdx「Colors」）。

local DEFAULT_AGENT = "opencode"
local AGENT_NAMES = { codex = true, opencode = true, omp = true, dst = true }
local AGENT_FILE = "~/.config/hao-ai/default-agent"
local WINDOW_APP_ID = "hao-ai"

local agent = DEFAULT_AGENT
local agentMtime = nil
local panelOpen = false
local haoWindowIds = {}
local subscription = nil

local function trim(s)
  s = string.gsub(s, "^%s+", "")
  s = string.gsub(s, "%s+$", "")
  return s
end

local function readAgent()
  local raw = noctalia.readFile(AGENT_FILE)
  if type(raw) ~= "string" then
    return DEFAULT_AGENT
  end
  local name = trim(raw)
  if AGENT_NAMES[name] == true then
    return name
  end
  return DEFAULT_AGENT
end

-- 只在文件 mtime 变化时重读，避免每次 tick 都碰磁盘。
local function refreshAgent(force)
  local info = noctalia.fileInfo(AGENT_FILE)
  local mtime = info and info.mtime or nil
  if force or mtime ~= agentMtime then
    agentMtime = mtime
    agent = readAgent()
    return true
  end
  return false
end

local function paint()
  barWidget.setGlyph("robot")
  barWidget.setText(agent)
  if panelOpen then
    barWidget.setColor("primary")
    barWidget.setGlyphColor("primary")
  else
    -- 默认模式下的 on_surface 保留 widget 自身配置的 color / icon_color
    barWidget.setColor("on_surface")
    barWidget.setGlyphColor("on_surface")
  end
  barWidget.setTooltip({
    { key = "HAO AI", value = agent },
    { key = "左键", value = panelOpen and "收起" or "呼出" },
    { key = "右键", value = "切换默认 Agent" },
  })
end

local function onWindowSnapshot(windows)
  haoWindowIds = {}
  local open = false
  for _, win in ipairs(windows) do
    if win.app_id == WINDOW_APP_ID then
      haoWindowIds[win.id] = true
      open = true
    end
  end
  panelOpen = open
  paint()
end

local function handleEvent(event, data)
  if event == "WindowsChanged" then
    onWindowSnapshot(data and data.windows or {})
  elseif event == "WindowOpenedOrChanged" then
    local win = data and data.window
    if win and win.app_id == WINDOW_APP_ID then
      haoWindowIds[win.id] = true
      panelOpen = true
      paint()
    end
  elseif event == "WindowClosed" then
    -- niri 的 schema 是 {"id":N}；兼容直接给数字的旧格式
    local id = type(data) == "number" and data or (data and data.id)
    if id ~= nil and haoWindowIds[id] then
      haoWindowIds[id] = nil
      if next(haoWindowIds) == nil then
        panelOpen = false
        paint()
      end
    end
  elseif event == "reset" then
    -- 连接断开：丢弃旧状态，niri 重新握手后会补一份 WindowsChanged 快照
    haoWindowIds = {}
    panelOpen = false
    paint()
  end
end

agent = readAgent()
paint()

-- 窗口状态靠事件，update 只做 Agent 名变化兜底（文件 mtime 变了才读）
pcall(noctalia.setUpdateInterval, 5000)

subscription = noctalia.compositor.subscribe({}, handleEvent)
if subscription == nil then
  noctalia.log("hao/ai-agent: compositor event stream unavailable, highlight disabled")
end

function onClick()
  noctalia.runAsync({ "hao-agent-toggle" })
end

function onRightClick()
  noctalia.runAsync({ "hao-agent-pick-default" }, function(result)
    if result and result.exitCode ~= 0 then
      noctalia.log("hao-agent-pick-default failed: " .. tostring(result.stderr))
    end
    refreshAgent(true)
    paint()
  end)
end

function update()
  if refreshAgent(false) then
    paint()
  end
end

function onExit(_signal, _reason)
  if subscription ~= nil then
    noctalia.compositor.unsubscribe(subscription)
    subscription = nil
  end
end
