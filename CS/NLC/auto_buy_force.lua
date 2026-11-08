-- @author YINtx, deepseekV41Flash
-- @uid 1
-- https://space.bilibili.com/1594668962

--[[
    自动重购 — 复活后自动买枪买道具
    安装：C:\\neverwin\\scripts\\ ，Lua 页面加载。不需要 insecure。
]]

if type(ui.sidebar) == "function" then ui.sidebar("自动重购", "user") end

local tab = ui.tab("自动重购")
local g = tab:group("主设置")

-- Lua API：elem:depends / elem:tooltip（老版本没有就忽略）
local function 依赖(元素, 开关, 值)
    if 元素 and type(元素.depends) == "function" then 元素:depends(开关, 值) end
    return 元素
end

local 启用      = g:checkbox("启用", true)
local 延迟      = g:slider_int("复活后延迟（毫秒）", 0, 2000, 400, "%d 毫秒")

g:divider("买什么")
local 主武器    = g:combo("主武器", {
    "不买", "AK-47", "M4A1", "M4A1-S", "AWP", "SSG 08", "AUG", "SG 553",
    "FAMAS", "GALIL AR", "MP9", "MAC-10", "MP7", "UMP-45", "P90",
    "NOVA", "XM1014", "MAG-7", "SAWED-OFF", "NEGEV", "M249",
}, 3)
local 副武器    = g:combo("副武器", {
    "不买", "Glock-18", "USP-S", "P2000", "P250", "Desert Eagle", "R8 Revolver",
    "Five-SeveN", "Tec-9", "CZ75-Auto", "Dual Berettas",
}, 0)

local 买护甲    = g:checkbox("护甲（vest + vesthelm）", true)
local 买拆弹器  = g:checkbox("拆弹器", true)
local 买电击枪  = g:checkbox("电击枪", false)

g:divider("道具")
local 买高爆    = g:checkbox("高爆手雷", true)
local 买闪光    = g:checkbox("闪光弹", true)
local 买烟雾    = g:checkbox("烟雾弹", true)
local 买燃烧    = g:checkbox("燃烧瓶/燃烧弹", false)

g:divider("热键")
local 热键      = g:keybind("按住启用（0 = 常开）", 0)

g:divider("调试")
local 日志      = g:checkbox("输出日志", false)

依赖(延迟, 启用)
依赖(主武器, 启用)
依赖(副武器, 启用)
依赖(买护甲, 启用)
依赖(买拆弹器, 启用)
依赖(买电击枪, 启用)
依赖(买高爆, 启用)
依赖(买闪光, 启用)
依赖(买烟雾, 启用)
依赖(买燃烧, 启用)

local function 提示(元素, 文字)
    if 元素 and type(元素.tooltip) == "function" then 元素:tooltip(文字) end
end
提示(买拆弹器, "仅 CT 购买")
提示(买燃烧, "T 买燃烧瓶 / CT 买燃烧弹")

-- ===== 武器名 → buy 命令 =====
local 主武器命令 = {
    "", "ak47", "m4a1", "m4a1_silencer", "awp", "ssg08", "aug", "sg556",
    "famas", "galil", "mp9", "mac10", "mp7", "ump45", "p90",
    "nova", "xm1014", "mag7", "sawedoff", "negev", "m249",
}
local 副武器命令 = {
    "", "glock", "usp_silencer", "hkp2000", "p250", "deagle", "revolver",
    "fiveseven", "tec9", "cz75a", "elite",
}

-- ===== 状态 =====
local 之前存活 = false
local 已初始化 = false
local 死亡时间 = 0
local 已经买过 = true
local 上次触发 = 0

-- globals.realtime 在不同版本里可能是数字字段，也可能是函数，统一取值
local function 时间()
    local t = globals.realtime
    if type(t) == "number" then return t end
    if t then
        local ok, v = pcall(t)
        if ok and type(v) == "number" then return v end
    end
    local c = globals.curtime
    if type(c) == "number" then return c end
    if c then
        local ok, v = pcall(c)
        if ok and type(v) == "number" then return v end
    end
    return 0
end

-- ===== 输出（只打游戏控制台）=====
local function 原文(文字)
    if type(log) == "table" and type(log.console) == "function" then
        local ok = pcall(log.console, 文字)
        if ok then return end
    end
    print(文字)
end

local function 记(文字)
    if not 日志:get() then return end
    原文("[自动重购] " .. 文字)
end

local function 强制输出(文字)
    原文("[自动重购] " .. 文字)
end

-- ===== 购买 =====
local function 买(命令)
    if not 命令 or 命令 == "" then return end
    local ok, err = pcall(engine.exec, "buy " .. 命令)
    if ok then 记("buy " .. 命令) else 记("buy 失败 " .. 命令 .. " : " .. tostring(err)) end
end

local function 在对局内()
    if type(engine.in_game) ~= "function" then return true end
    local ok, v = pcall(engine.in_game)
    return ok and v ~= false
end

local function 执行购买()
    if not 在对局内() then 记("不在对局内，跳过购买") return end
    local pawn = entity.local_pawn()
    if not pawn or not pawn:alive() then
        已经买过 = false   -- 还没真正复活，留给下一次上升沿重试
        记("还没复活，跳过购买")
        return
    end
    local 是CT = false
    if pawn.team then
        local okt, t = pcall(function() return pawn:team() end)
        if okt and t == 3 then 是CT = true end
    end

    local 主 = 主武器命令[(主武器:get() or 0) + 1]
    local 副 = 副武器命令[(副武器:get() or 0) + 1]
    买(主)
    买(副)

    if 买护甲:get() then
        -- vesthelm 已包含护甲，先买；钱不够时再单独补 vest
        买("vesthelm")
        买("vest")
    end
    if 买拆弹器:get() and 是CT then 买("defuser") end
    if 买电击枪:get() then 买("taser") end

    if 买高爆:get() then 买("hegrenade") end
    if 买闪光:get() then 买("flashbang") end
    if 买烟雾:get() then 买("smokegrenade") end
    if 买燃烧:get() then 买(是CT and "incgrenade" or "molotov") end

    记("购买流程结束")
end

local function 热键允许()
    local k = 热键:get()
    if not k or k == 0 then return true end
    return 热键:active()
end

local function 该买吗()
    if 死亡时间 <= 0 then return nil, "还没死过" end
    local 距今 = 时间() - 死亡时间
    if 距今 > 30 then return nil, string.format("距离死亡 %.1f 秒，太久", 距今) end
    if 已经买过 then return nil, "本次死亡已经买过" end
    return 距今
end

local function 复活了(来源, 距今)
    local now = 时间()
    if now - 上次触发 < 0.3 then return end
    上次触发 = now
    记(string.format("检测到复活（%s，死亡后 %.2f 秒）", 来源, 距今 or 0))
    client.delay(延迟:get() / 1000, function()
        if 启用:get() and 热键允许() then
            local ok, err = pcall(执行购买)
            if not ok then 记("购买异常: " .. tostring(err)) end
        end
    end)
end

-- ===== 诊断 =====
local function 打印配置()
    强制输出("===== 购买相关 config 字段 =====")
    for _, k in ipairs({
        "features.automatic_purchase",
        "features.purchase_primary", "features.purchase_secondary", "features.purchase_items",
        "auto_buy.enabled", "auto_buy.primary", "auto_buy.secondary", "auto_buy.armor",
        "auto_buy.grenades", "auto_buy.defuser", "auto_buy.taser",
    }) do
        local ok, v = pcall(config.get, k)
        if ok and v ~= nil then
            if type(v) == "table" then
                local parts = {}
                for i = 1, math.min(#v, 20) do parts[#parts + 1] = tostring(v[i]) end
                强制输出(string.format("%s = table[%d] { %s }", k, #v, table.concat(parts, ", ")))
            else
                强制输出(string.format("%s = %s (%s)", k, tostring(v), type(v)))
            end
        else
            强制输出(k .. " = <不存在>")
        end
    end
    强制输出("===== 结束 =====")
end

-- ===== 按钮（函数都定义完了才创建）=====
local 按钮诊断 = g:button("打印配置（诊断）")
按钮诊断:callback(function()
    local ok, err = pcall(打印配置)
    if not ok then 强制输出("诊断失败: " .. tostring(err)) end
end)

local 按钮即买 = g:button("立即买一次（测试）")
按钮即买:callback(function()
    强制输出("手动触发购买")
    local ok, err = pcall(执行购买)
    if not ok then 强制输出("购买异常: " .. tostring(err)) end
end)

-- ===== 事件 =====
local 死亡事件 = events.on("player_death", function(e)
    if not 启用:get() then return end
    local pawn = e:get_pawn("userid")
    if pawn and pawn:is_local() then
        死亡时间 = 时间()
        已经买过 = false
        记("检测到死亡")
    end
end)

local 出生事件 = events.on("player_spawn", function(e)
    if not 启用:get() then return end
    local pawn = e:get_pawn("userid")
    if not pawn or not pawn:is_local() then return end
    local 距今, 原因 = 该买吗()
    if 距今 then
        已经买过 = true
        复活了("player_spawn", 距今)
    else
        记("player_spawn 跳过：" .. tostring(原因))
    end
end)

local 事件 = events.on("createmove", function(cmd)
    if not 启用:get() then 之前存活 = false return end
    if not 热键允许() then return end
    local pawn = entity.local_pawn()
    if not pawn then 之前存活 = false return end
    local alive = pawn:alive()
    if not 已初始化 then
        之前存活 = alive
        已初始化 = true
        return
    end
    if alive and not 之前存活 and not 已经买过 then
        local 距今 = 该买吗()
        if 距今 then
            已经买过 = true
            复活了("alive 上升沿", 距今)
        end
    end
    之前存活 = alive
end)

local 换图 = events.on("level_init", function(value)
    之前存活 = false
    死亡时间 = 0
    已经买过 = true
    记("切换地图")
end)

events.on("unload", function()
    events.off(死亡事件)
    events.off(出生事件)
    events.off(事件)
    events.off(换图)
end)
