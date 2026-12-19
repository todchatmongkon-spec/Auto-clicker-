

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")

local player = Players.LocalPlayer
local host = (gethui and gethui()) or player:WaitForChild("PlayerGui")
local old = host:FindFirstChild("AutoClickUI")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "AutoClickUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 999
gui.Parent = host

local vp = workspace.CurrentCamera.ViewportSize
local inset = GuiService:GetGuiInset()

-- ====== ค่าตั้งต้น ======
local cfg = {
    X = math.floor(vp.X / 2),
    Y = math.floor(vp.Y / 2),
    Size = 30,          -- รัศมีวง
    Spacing = 1,        -- ระยะห่างจุด (1 = กดทุกพิกเซล)
    CPS = 500,          -- คลิกต่อวินาที
    FillAll = true,     -- ไล่กดทุกจุดในวง (false = สุ่ม)
    OneShot = false,    -- กดครบทุกจุดรอบเดียวแล้วหยุด
    Sweep = false,      -- ไล่วงแนวนอน + ขยับขึ้น
    SweepRange = 200,
    SweepSpeed = 100,
    StepUp = 40,
    UpRange = 300,
    Trans = 0.6,
    Color = Color3.fromRGB(255, 70, 70),

    -- ปรับให้กดตรงวง (แก้กดไม่ถึงด้านขวา)
    OffsetX = 0,        -- + = เลื่อนจุดกดไปขวา
    OffsetY = 0,        -- + = เลื่อนจุดกดลงล่าง
    ScaleX = 1,         -- ขยายระยะซ้าย-ขวาจากกลางวง (1 = ปกติ, >1 = กว้างขึ้น)
}
local running = false

-- ====== คาลิเบรต (เทียบตำแหน่งที่สั่งกับตำแหน่งเมาส์จริง) ======
-- เมาส์จริง = a * ที่สั่ง + b
local cal = { ax = 1, bx = 0, ay = 1, by = 0, ok = false }
local calLbl

-- ====== ธีม ======
local BG = Color3.fromRGB(24, 24, 32)
local CARD = Color3.fromRGB(38, 38, 50)
local ACCENT = Color3.fromRGB(60, 130, 255)
local GREEN = Color3.fromRGB(40, 170, 90)
local RED = Color3.fromRGB(215, 65, 65)
local TXT = Color3.fromRGB(235, 235, 240)
local SUB = Color3.fromRGB(150, 150, 165)

local function corner(o, r)
    Instance.new("UICorner", o).CornerRadius = UDim.new(0, r or 8)
end

-- ====== วงแสดงตำแหน่ง ======
local ring = Instance.new("Frame")
ring.AnchorPoint = Vector2.new(0.5, 0.5)
ring.BorderSizePixel = 0
ring.ZIndex = 1
ring.Parent = gui
corner(ring, 999)
local stroke = Instance.new("UIStroke", ring)
stroke.Thickness = 2

local dot = Instance.new("Frame")
dot.AnchorPoint = Vector2.new(0.5, 0.5)
dot.Size = UDim2.fromOffset(8, 8)
dot.BackgroundColor3 = Color3.new(1, 1, 1)
dot.BorderSizePixel = 0
dot.ZIndex = 2
dot.Visible = false
dot.Parent = gui
corner(dot, 999)

local function applyColor()
    ring.BackgroundColor3 = cfg.Color
    ring.BackgroundTransparency = cfg.Trans
    stroke.Color = cfg.Color
end
applyColor()

local function updateRing(cx, cy)
    local r = math.max(cfg.Size, 4)
    ring.Size = UDim2.fromOffset(r * 2, r * 2)
    ring.Position = UDim2.fromOffset(cx, cy)
end

-- ====== จุดทั้งหมดในวง (ครบถึงขอบ ไม่ซ้ำพิกเซล) ======
local points, pIndex = {}, 1
local infoLbl

local function rebuildPoints()
    points = {}
    local seen = {}
    local r = math.max(cfg.Size, 0)
    local s = math.max(cfg.Spacing, 1)
    local function add(x, y)
        x, y = math.floor(x + 0.5), math.floor(y + 0.5)
        local k = x .. "," .. y
        if not seen[k] then
            seen[k] = true
            table.insert(points, Vector2.new(x, y))
        end
    end
    if r == 0 then
        add(0, 0)
    else
        local rows = math.max(math.ceil(2 * r / s), 1)
        local dy = 2 * r / rows
        for i = 0, rows do
            local y = -r + i * dy -- แถวแรก = ขอบบน, แถวสุดท้าย = ขอบล่างพอดี
            local half = math.sqrt(math.max(r * r - y * y, 0))
            if half < 0.5 then
                add(0, y)
            else
                local cols = math.max(math.ceil(2 * half / s), 1)
                local dx = 2 * half / cols
                for j = 0, cols do
                    add(-half + j * dx, y)
                end
            end
        end
    end
    pIndex = 1
end

local function refreshInfo()
    if infoLbl then
        infoLbl.Text = string.format("%d จุด / รอบละ %.1f วิ", #points, #points / math.max(cfg.CPS, 1))
    end
end
rebuildPoints()

-- สถานะไล่แนวนอน
local sweepX, dir, rowUp = 0, 1, 0
local function resetSweep() sweepX, dir, rowUp = 0, 1, 0 end

-- ====== ลากได้ (รองรับนิ้ว) + แตะ ======
local function makeDraggable(obj, handle, onTap)
    local dragging, moved, startIn, startPos = false, false, nil, nil
    handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch
            or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging, moved = true, false
            startIn, startPos = i.Position, obj.Position
        end
    end)
    UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.Touch
            or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local d = i.Position - startIn
            if d.Magnitude > 8 then moved = true end
            if moved then
                obj.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                    startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end)
    UIS.InputEnded:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.Touch
            or i.UserInputType == Enum.UserInputType.MouseButton1) then
            dragging = false
            if not moved and onTap then onTap() end
        end
    end)
end

-- ====== ปุ่มลอย ======
local startFloat = Instance.new("TextButton")
startFloat.Size = UDim2.fromOffset(60, 60)
startFloat.Position = UDim2.new(0, 12, 0.5, -70)
startFloat.BackgroundColor3 = GREEN
startFloat.Text = "▶"
startFloat.TextColor3 = Color3.new(1, 1, 1)
startFloat.TextSize = 26
startFloat.Font = Enum.Font.GothamBold
startFloat.AutoButtonColor = false
startFloat.ZIndex = 20
startFloat.Parent = gui
corner(startFloat, 999)

local menuFloat = Instance.new("TextButton")
menuFloat.Size = UDim2.fromOffset(48, 48)
menuFloat.Position = UDim2.new(0, 18, 0.5, 4)
menuFloat.BackgroundColor3 = ACCENT
menuFloat.Text = "☰"
menuFloat.TextColor3 = Color3.new(1, 1, 1)
menuFloat.TextSize = 22
menuFloat.Font = Enum.Font.GothamBold
menuFloat.AutoButtonColor = false
menuFloat.ZIndex = 20
menuFloat.Parent = gui
corner(menuFloat, 999)

-- ====== แผงเมนู ======
local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(1, 0)
panel.Position = UDim2.new(1, -10, 0, 10)
panel.Size = UDim2.fromOffset(290, math.min(vp.Y - 20, 440))
panel.BackgroundColor3 = BG
panel.ZIndex = 10
panel.Parent = gui
corner(panel, 14)

local header = Instance.new("TextButton")
header.Size = UDim2.new(1, -52, 0, 40)
header.BackgroundTransparency = 1
header.Text = "  ⚡ AUTO CLICK  (ลากย้ายได้)"
header.TextColor3 = TXT
header.TextXAlignment = Enum.TextXAlignment.Left
header.TextSize = 14
header.Font = Enum.Font.GothamBold
header.AutoButtonColor = false
header.ZIndex = 11
header.Parent = panel
makeDraggable(panel, header)

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.fromOffset(34, 28)
closeBtn.Position = UDim2.new(1, -40, 0, 6)
closeBtn.BackgroundColor3 = CARD
closeBtn.Text = "❌"
closeBtn.TextColor3 = TXT
closeBtn.TextSize = 15
closeBtn.Font = Enum.Font.GothamBold
closeBtn.ZIndex = 11
closeBtn.Parent = panel
corner(closeBtn, 8)

local scroll = Instance.new("ScrollingFrame")
scroll.Position = UDim2.new(0, 8, 0, 44)
scroll.Size = UDim2.new(1, -16, 1, -52)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new()
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.ZIndex = 11
scroll.Parent = panel

local list = Instance.new("UIListLayout", scroll)
list.Padding = UDim.new(0, 6)
list.SortOrder = Enum.SortOrder.LayoutOrder

local order = 0
local function nextOrder() order = order + 1 return order end

local function section(text)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, 0, 0, 22)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = SUB
    l.TextSize = 12
    l.Font = Enum.Font.GothamBold
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.LayoutOrder = nextOrder()
    l.ZIndex = 12
    l.Parent = scroll
end

local boxes = {}

local function setVal(key, v)
    cfg[key] = v
    if boxes[key] then boxes[key].Text = tostring(v) end
    if key == "Size" or key == "Spacing" then rebuildPoints() end
    if key == "Trans" then applyColor() end
    refreshInfo()
end

local function stepper(text, key, step, min, max)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 42)
    row.BackgroundColor3 = CARD
    row.LayoutOrder = nextOrder()
    row.ZIndex = 12
    row.Parent = scroll
    corner(row, 10)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0, 100, 1, 0)
    lbl.Position = UDim2.new(0, 10, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = TXT
    lbl.TextSize = 13
    lbl.Font = Enum.Font.Gotham
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.ZIndex = 13
    lbl.Parent = row

    local function btn(t, xoff)
        local b = Instance.new("TextButton")
        b.Size = UDim2.fromOffset(34, 32)
        b.AnchorPoint = Vector2.new(1, 0.5)
        b.Position = UDim2.new(1, xoff, 0.5, 0)
        b.BackgroundColor3 = ACCENT
        b.Text = t
        b.TextColor3 = Color3.new(1, 1, 1)
        b.TextSize = 20
        b.Font = Enum.Font.GothamBold
        b.ZIndex = 13
        b.Parent = row
        corner(b, 8)
        return b
    end
    local plus = btn("+", -6)
    local minus = btn("−", -108)

    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(60, 32)
    box.AnchorPoint = Vector2.new(1, 0.5)
    box.Position = UDim2.new(1, -44, 0.5, 0)
    box.BackgroundColor3 = BG
    box.TextColor3 = TXT
    box.TextSize = 13
    box.Font = Enum.Font.GothamBold
    box.Text = tostring(cfg[key])
    box.ClearTextOnFocus = false
    box.ZIndex = 13
    box.Parent = row
    corner(box, 8)
    boxes[key] = box

    local function clamp(v)
        v = math.floor(v * 100 + 0.5) / 100
        if min then v = math.max(min, v) end
        if max then v = math.min(max, v) end
        return v
    end
    plus.MouseButton1Click:Connect(function() setVal(key, clamp(cfg[key] + step)) end)
    minus.MouseButton1Click:Connect(function() setVal(key, clamp(cfg[key] - step)) end)
    box.FocusLost:Connect(function()
        local n = tonumber(box.Text)
        if n then setVal(key, clamp(n)) else box.Text = tostring(cfg[key]) end
    end)
end

local function toggleRow(text, key, onChange)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 42)
    row.BackgroundColor3 = CARD
    row.LayoutOrder = nextOrder()
    row.ZIndex = 12
    row.Parent = scroll
    corner(row, 10)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -90, 1, 0)
    lbl.Position = UDim2.new(0, 10, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = TXT
    lbl.TextSize = 13
    lbl.Font = Enum.Font.Gotham
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.ZIndex = 13
    lbl.Parent = row

    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(70, 30)
    b.AnchorPoint = Vector2.new(1, 0.5)
    b.Position = UDim2.new(1, -6, 0.5, 0)
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 13
    b.Font = Enum.Font.GothamBold
    b.ZIndex = 13
    b.Parent = row
    corner(b, 15)

    local function paint()
        b.Text = cfg[key] and "เปิด" or "ปิด"
        b.BackgroundColor3 = cfg[key] and GREEN or Color3.fromRGB(90, 90, 105)
    end
    paint()
    b.MouseButton1Click:Connect(function()
        cfg[key] = not cfg[key]
        paint()
        if onChange then onChange() end
    end)
end

local function bigButton(text, color, cb)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, 0, 0, 42)
    b.BackgroundColor3 = color
    b.Text = text
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 14
    b.Font = Enum.Font.GothamBold
    b.LayoutOrder = nextOrder()
    b.ZIndex = 12
    b.Parent = scroll
    corner(b, 10)
    b.MouseButton1Click:Connect(cb)
    return b
end

-- ====== ตัวเลือกแตะหน้าจอเพื่อเลือกจุด ======
local pickOverlay = Instance.new("TextButton")
pickOverlay.Size = UDim2.fromScale(1, 1)
pickOverlay.BackgroundColor3 = Color3.new(0, 0, 0)
pickOverlay.BackgroundTransparency = 0.6
pickOverlay.Text = "แตะจุดที่ต้องการบนหน้าจอ"
pickOverlay.TextColor3 = Color3.new(1, 1, 1)
pickOverlay.TextSize = 20
pickOverlay.Font = Enum.Font.GothamBold
pickOverlay.AutoButtonColor = false
pickOverlay.ZIndex = 100
pickOverlay.Visible = false
pickOverlay.Parent = gui

pickOverlay.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch
        or i.UserInputType == Enum.UserInputType.MouseButton1 then
        setVal("X", math.floor(i.Position.X))
        setVal("Y", math.floor(i.Position.Y + inset.Y))
        pickOverlay.Visible = false
        panel.Visible = true
    end
end)

-- ====== คาลิเบรต ======
local function calText()
    if not calLbl then return end
    if cal.ok then
        calLbl.Text = string.format("คาลิเบรต: X×%.3f %+.0f | Y×%.3f %+.0f",
            cal.ax, cal.bx, cal.ay, cal.by)
    else
        calLbl.Text = "คาลิเบรต: ยังไม่ได้ทำ/ไม่สำเร็จ (ใช้ปรับมือได้)"
    end
end

local calibrating = false
local function calibrate()
    if calibrating or running then return end
    calibrating = true
    if calLbl then calLbl.Text = "กำลังคาลิเบรต..." end

    local function probe(x, y)
        local ok = pcall(function() VIM:SendMouseMoveEvent(x, y, game) end)
        if not ok then return nil end
        task.wait(0.15)
        local ok2, m = pcall(function() return UIS:GetMouseLocation() end)
        if ok2 then return m end
        return nil
    end

    local x1, x2 = vp.X * 0.2, vp.X * 0.8
    local y1, y2 = vp.Y * 0.3, vp.Y * 0.7
    local m1 = probe(x1, y1)
    local m2 = probe(x2, y2)

    cal.ok = false
    if m1 and m2 and math.abs(m2.X - m1.X) > 5 and math.abs(m2.Y - m1.Y) > 5 then
        local ax = (m2.X - m1.X) / (x2 - x1)
        local ay = (m2.Y - m1.Y) / (y2 - y1)
        if ax > 0.5 and ax < 2 and ay > 0.5 and ay < 2 then
            cal.ax, cal.ay = ax, ay
            cal.bx = m1.X - ax * x1
            cal.by = m1.Y - ay * y1
            cal.ok = true
        end
    end
    if not cal.ok then
        cal.ax, cal.bx, cal.ay, cal.by = 1, 0, 1, 0
    end
    calText()
    calibrating = false
end

-- แปลงจุดเป้าหมาย (พิกัดเดียวกับวง) -> พิกัดที่ส่งให้ VIM
local function mapPoint(px, py, cx)
    local tx = cx + (px - cx) * cfg.ScaleX + cfg.OffsetX
    local ty = py + cfg.OffsetY
    return (tx - cal.bx) / cal.ax, (ty - cal.by) / cal.ay
end

-- ====== เมนูตั้งค่า ======
section("ตำแหน่ง")
stepper("X", "X", 10, 0)
stepper("Y", "Y", 10, 0)
bigButton("📍 แตะหน้าจอเพื่อเลือกจุด", ACCENT, function()
    panel.Visible = false
    pickOverlay.Visible = true
end)

section("วงที่กด")
stepper("ขนาดวง", "Size", 5, 0, 300)
stepper("ระยะห่างจุด", "Spacing", 1, 1, 50)
stepper("คลิก/วินาที", "CPS", 20, 1, 3000)
toggleRow("ไล่กดทุกจุดในวง", "FillAll")
toggleRow("รอบเดียวแล้วหยุด", "OneShot")

infoLbl = Instance.new("TextLabel")
infoLbl.Size = UDim2.new(1, 0, 0, 20)
infoLbl.BackgroundTransparency = 1
infoLbl.TextColor3 = SUB
infoLbl.TextSize = 12
infoLbl.Font = Enum.Font.Gotham
infoLbl.LayoutOrder = nextOrder()
infoLbl.ZIndex = 12
infoLbl.Parent = scroll
refreshInfo()

section("ปรับให้กดตรงวง (แก้ไม่ถึงขวา)")
bigButton("🎯 คาลิเบรตอัตโนมัติ", ACCENT, function() task.spawn(calibrate) end)
calLbl = Instance.new("TextLabel")
calLbl.Size = UDim2.new(1, 0, 0, 20)
calLbl.BackgroundTransparency = 1
calLbl.TextColor3 = SUB
calLbl.TextSize = 11
calLbl.Font = Enum.Font.Gotham
calLbl.LayoutOrder = nextOrder()
calLbl.ZIndex = 12
calLbl.Parent = scroll
calText()
stepper("ชดเชยซ้าย-ขวา", "OffsetX", 5, -500, 500)
stepper("ชดเชยบน-ล่าง", "OffsetY", 5, -500, 500)
stepper("ขยายแนวนอน ×", "ScaleX", 0.05, 0.5, 3)

section("ไล่แนวนอน + ขยับขึ้น")
toggleRow("เปิดโหมดไล่", "Sweep", resetSweep)
stepper("ระยะซ้าย-ขวา", "SweepRange", 20, 0)
stepper("ความเร็วไล่", "SweepSpeed", 20, 1)
stepper("ขยับขึ้น/รอบ", "StepUp", 5, 1)
stepper("ขึ้นสูงสุด", "UpRange", 20, 0)

section("สี highlight")
local colorRow = Instance.new("Frame")
colorRow.Size = UDim2.new(1, 0, 0, 42)
colorRow.BackgroundColor3 = CARD
colorRow.LayoutOrder = nextOrder()
colorRow.ZIndex = 12
colorRow.Parent = scroll
corner(colorRow, 10)
local cl = Instance.new("UIListLayout", colorRow)
cl.FillDirection = Enum.FillDirection.Horizontal
cl.HorizontalAlignment = Enum.HorizontalAlignment.Center
cl.VerticalAlignment = Enum.VerticalAlignment.Center
cl.Padding = UDim.new(0, 8)

for _, c in ipairs({
    Color3.fromRGB(255, 70, 70), Color3.fromRGB(255, 200, 40),
    Color3.fromRGB(60, 220, 110), Color3.fromRGB(60, 170, 255),
    Color3.fromRGB(200, 90, 255), Color3.fromRGB(255, 255, 255),
}) do
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(34, 30)
    b.BackgroundColor3 = c
    b.Text = ""
    b.ZIndex = 13
    b.Parent = colorRow
    corner(b, 8)
    b.MouseButton1Click:Connect(function()
        cfg.Color = c
        applyColor()
    end)
end
stepper("ความโปร่ง 0-1", "Trans", 0.1, 0, 1)

-- ====== เริ่ม/หยุด ======
local startBig
local function setRunning(v)
    running = v
    if v then resetSweep(); pIndex = 1 end
    startFloat.Text = v and "■" or "▶"
    startFloat.BackgroundColor3 = v and RED or GREEN
    if startBig then
        startBig.Text = v and "■ หยุด" or "▶ เริ่มกด"
        startBig.BackgroundColor3 = v and RED or GREEN
    end
    if not v then refreshInfo() end
end

startBig = bigButton("▶ เริ่มกด", GREEN, function() setRunning(not running) end)

makeDraggable(startFloat, startFloat, function() setRunning(not running) end)
makeDraggable(menuFloat, menuFloat, function() panel.Visible = not panel.Visible end)
closeBtn.MouseButton1Click:Connect(function() panel.Visible = false end)

UIS.InputBegan:Connect(function(input, gp)
    if not gp and input.KeyCode == Enum.KeyCode.F6 then setRunning(not running) end
end)

-- ====== คลิก ======
local function click(x, y)
    VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
    VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
end

local lastInfo = 0
local acc = 0

RunService.RenderStepped:Connect(function(dt)
    -- ไล่แนวนอน: ถึงขอบซ้าย/ขวา -> ขยับขึ้น 1 แถว จนถึงแถวบนสุดแล้วค่อยรีเซ็ต
    if cfg.Sweep and running then
        sweepX = sweepX + dir * cfg.SweepSpeed * dt
        local hit = false
        if sweepX >= cfg.SweepRange then
            sweepX = cfg.SweepRange; dir = -1; hit = true
        elseif sweepX <= -cfg.SweepRange then
            sweepX = -cfg.SweepRange; dir = 1; hit = true
        end
        if hit then
            if rowUp >= cfg.UpRange then
                rowUp = 0
            else
                rowUp = math.min(rowUp + cfg.StepUp, cfg.UpRange)
            end
        end
    elseif not cfg.Sweep then
        sweepX, rowUp = 0, 0
    end

    local cx = cfg.X + sweepX
    local cy = cfg.Y - rowUp
    updateRing(cx, cy)

    if not running then
        acc = 0
        dot.Visible = false
        return
    end

    acc = acc + dt
    local interval = 1 / math.max(cfg.CPS, 1)
    local count = 0
    local finished = false
    while acc >= interval and count < 200 do
        acc = acc - interval
        count = count + 1
        local px, py
        if cfg.FillAll then
            local o = points[pIndex]
            px, py = cx + o.X, cy + o.Y
            pIndex = pIndex + 1
            if pIndex > #points then
                pIndex = 1
                if cfg.OneShot then finished = true end
            end
        else
            local ang = math.random() * math.pi * 2
            local d = math.sqrt(math.random()) * cfg.Size
            px, py = cx + math.cos(ang) * d, cy + math.sin(ang) * d
        end
        local sx, sy = mapPoint(px, py, cx)
        click(sx, sy)
        dot.Visible = true
        dot.Position = UDim2.fromOffset(px, py)
        if finished then
            setRunning(false)
            infoLbl.Text = "กดครบทุกจุดแล้ว ✔ (" .. #points .. " จุด)"
            return
        end
    end
    if count >= 200 then acc = 0 end

    if os.clock() - lastInfo > 0.2 then
        lastInfo = os.clock()
        infoLbl.Text = string.format("กำลังกด %d/%d จุด", pIndex, #points)
    end
end)

-- คาลิเบรตครั้งแรกอัตโนมัติตอนเปิดสคริปต์
task.spawn(function()
    task.wait(0.5)
    calibrate()
end)
