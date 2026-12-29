--!nocheck

-- FREE OPEN SOURCE FOR YOU

-- ObsidianChess | Updated Core (13 Fixes) + Match Color Prompt + Passive Match UUID Anchor + Overlay Simple (No Key)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")

local localPlayer = Players.LocalPlayer
local camera = workspace.CurrentCamera

--// Carga remota directa desde GitHub (Obsidian-Glass)
local function loadObsidian()
	local rawUrl = "https://raw.githubusercontent.com/NewCreater87/Obsidian-Glass/refs/heads/main/ObsidianUI.lua"
	local ok, src = pcall(function()
		return game:HttpGet(rawUrl)
	end)
	if not ok or type(src) ~= "string" or #src == 0 then
		error("[ObsidianChess] Error descargando ObsidianUI desde GitHub: " .. tostring(src))
	end

	local fn, compileErr = loadstring(src)
	if not fn then
		error("[ObsidianChess] Error de sintaxis en ObsidianUI: " .. tostring(compileErr))
	end

	local okRun, lib = pcall(fn)
	if not okRun or type(lib) ~= "table" or type(lib.CreateWindow) ~= "function" then
		error("[ObsidianChess] Error ejecutando ObsidianUI: " .. tostring(lib))
	end

	return lib
end

local Obsidian = loadObsidian()

--// Perfiles de proyección (Portrait / Landscape 340x340)
local Profiles = {
	portrait  = { tl = Vector2.new(13, 108),  br = Vector2.new(349, 444), w = 336, h = 336, offset = Vector2.new(0, 0) },
	landscape = { tl = Vector2.new(370, 11),  br = Vector2.new(710, 351), w = 340, h = 340, offset = Vector2.new(0, 0) },
}

local function detectOrientation()
	local vp = (camera and camera.ViewportSize) or Vector2.new(718, 360)
	return (vp.X >= vp.Y) and "landscape" or "portrait"
end

--// Motor 8x8 con [Fix 1] Castling, [Fix 2] En Passant, [Fix 3] FEN, [Fix 7] Fallback, [Fix 8] Promo, [Fix 9] inCheck
local Chess = {}
local FILES = { a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8 }
local REV_FILES = { "a", "b", "c", "d", "e", "f", "g", "h" }
local PIECE_VAL = { p = 100, n = 320, b = 330, r = 500, q = 900, k = 20000 }
local VALID_PROMO = { q = true, r = true, b = true, n = true }

function Chess.newState()
	local b = {}
	for r = 1, 8 do b[r] = {} end
	local back = { "r", "n", "b", "q", "k", "b", "n", "r" }
	for c = 1, 8 do
		b[1][c] = { color = "w", type = back[c] }
		b[2][c] = { color = "w", type = "p" }
		b[7][c] = { color = "b", type = "p" }
		b[8][c] = { color = "b", type = back[c] }
	end
	return {
		board = b,
		turn = "w",
		castling = { wK = true, wQ = true, bK = true, bQ = true },
		ep = nil,
		halfmove = 0,
		ply = 0,
	}
end

function Chess.cloneBoard(b)
	local nb = {}
	for r = 1, 8 do
		nb[r] = {}
		for c = 1, 8 do
			local p = b[r][c]
			nb[r][c] = p and { color = p.color, type = p.type } or nil
		end
	end
	return nb
end

function Chess.cloneMeta(st)
	return {
		board = Chess.cloneBoard(st.board),
		turn = st.turn,
		castling = {
			wK = st.castling.wK, wQ = st.castling.wQ,
			bK = st.castling.bK, bQ = st.castling.bQ,
		},
		ep = st.ep and { r = st.ep.r, c = st.ep.c } or nil,
		halfmove = st.halfmove or 0,
		ply = st.ply or 0,
	}
end

function Chess.sq(r, c) return REV_FILES[c] .. tostring(r) end
function Chess.parseSq(s)
	if type(s) ~= "string" or #s < 2 then return nil end
	local c = FILES[string.lower(string.sub(s, 1, 1))]
	local r = tonumber(string.sub(s, 2, 2))
	if r and c and r >= 1 and r <= 8 and c >= 1 and c <= 8 then return r, c end
	return nil
end

function Chess.parseUci(uci)
	if type(uci) ~= "string" or #uci < 4 then return nil end
	local r1, c1 = Chess.parseSq(string.sub(uci, 1, 2))
	local r2, c2 = Chess.parseSq(string.sub(uci, 3, 4))
	if not r1 or not r2 then return nil end
	local promo = nil
	if #uci >= 5 then
		local p = string.lower(string.sub(uci, 5, 5))
		if not VALID_PROMO[p] then return nil end
		promo = p
	end
	return { fromR = r1, fromC = c1, toR = r2, toC = c2, promo = promo }
end

local function inside(r, c) return r >= 1 and r <= 8 and c >= 1 and c <= 8 end

local function ray(board, r, c, col, dr, dc, out)
	local nr, nc = r + dr, c + dc
	while inside(nr, nc) do
		local t = board[nr][nc]
		if not t then
			table.insert(out, { fromR = r, fromC = c, toR = nr, toC = nc })
		else
			if t.color ~= col then table.insert(out, { fromR = r, fromC = c, toR = nr, toC = nc }) end
			break
		end
		nr += dr; nc += dc
	end
end

local function isSquareAttacked(board, tr, tc, byColor)
	local pDir = byColor == "w" and -1 or 1
	local pr = tr + pDir
	if inside(pr, tc - 1) then
		local p = board[pr][tc - 1]
		if p and p.color == byColor and p.type == "p" then return true end
	end
	if inside(pr, tc + 1) then
		local p = board[pr][tc + 1]
		if p and p.color == byColor and p.type == "p" then return true end
	end
	for _, d in ipairs({ { -2, -1 }, { -2, 1 }, { -1, -2 }, { -1, 2 }, { 1, -2 }, { 1, 2 }, { 2, -1 }, { 2, 1 } }) do
		local nr, nc = tr + d[1], tc + d[2]
		if inside(nr, nc) then
			local p = board[nr][nc]
			if p and p.color == byColor and p.type == "n" then return true end
		end
	end
	for dr = -1, 1 do for dc = -1, 1 do
		if dr ~= 0 or dc ~= 0 then
			local nr, nc = tr + dr, tc + dc
			if inside(nr, nc) then
				local p = board[nr][nc]
				if p and p.color == byColor and p.type == "k" then return true end
			end
		end
	end end
	for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
		local nr, nc = tr + d[1], tc + d[2]
		while inside(nr, nc) do
			local p = board[nr][nc]
			if p then
				if p.color == byColor and (p.type == "r" or p.type == "q") then return true end
				break
			end
			nr += d[1]; nc += d[2]
		end
	end
	for _, d in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
		local nr, nc = tr + d[1], tc + d[2]
		while inside(nr, nc) do
			local p = board[nr][nc]
			if p then
				if p.color == byColor and (p.type == "b" or p.type == "q") then return true end
				break
			end
			nr += d[1]; nc += d[2]
		end
	end
	return false
end

function Chess.inCheck(board, col)
	local kr, kc
	for r = 1, 8 do for c = 1, 8 do
		local p = board[r][c]
		if p and p.color == col and p.type == "k" then kr, kc = r, c end
	end end
	if not kr then return false end
	local enemy = col == "w" and "b" or "w"
	return isSquareAttacked(board, kr, kc, enemy)
end

function Chess.pseudo(st, r, c)
	local board = st.board
	local p = board[r][c]
	if not p then return {} end
	local out, col = {}, p.color
	local enemy = col == "w" and "b" or "w"

	if p.type == "p" then
		local dir = col == "w" and 1 or -1
		local sr = col == "w" and 2 or 7
		if inside(r + dir, c) and not board[r + dir][c] then
			table.insert(out, { fromR = r, fromC = c, toR = r + dir, toC = c })
			if r == sr and not board[r + dir * 2][c] then
				table.insert(out, { fromR = r, fromC = c, toR = r + dir * 2, toC = c })
			end
		end
		for _, dc in ipairs({ -1, 1 }) do
			local nc = c + dc
			if inside(r + dir, nc) then
				local t = board[r + dir][nc]
				if t and t.color ~= col then
					table.insert(out, { fromR = r, fromC = c, toR = r + dir, toC = nc })
				elseif st.ep and st.ep.r == r + dir and st.ep.c == nc then
					table.insert(out, { fromR = r, fromC = c, toR = r + dir, toC = nc, enPassant = true })
				end
			end
		end
	elseif p.type == "n" then
		for _, d in ipairs({ { -2, -1 }, { -2, 1 }, { -1, -2 }, { -1, 2 }, { 1, -2 }, { 1, 2 }, { 2, -1 }, { 2, 1 } }) do
			local nr, nc = r + d[1], c + d[2]
			if inside(nr, nc) and (not board[nr][nc] or board[nr][nc].color ~= col) then
				table.insert(out, { fromR = r, fromC = c, toR = nr, toC = nc })
			end
		end
	elseif p.type == "b" then
		for _, d in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do ray(board, r, c, col, d[1], d[2], out) end
	elseif p.type == "r" then
		for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do ray(board, r, c, col, d[1], d[2], out) end
	elseif p.type == "q" then
		for _, d in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
			ray(board, r, c, col, d[1], d[2], out)
		end
	elseif p.type == "k" then
		for dr = -1, 1 do for dc = -1, 1 do
			if dr ~= 0 or dc ~= 0 then
				local nr, nc = r + dr, c + dc
				if inside(nr, nc) and (not board[nr][nc] or board[nr][nc].color ~= col) then
					table.insert(out, { fromR = r, fromC = c, toR = nr, toC = nc })
				end
			end
		end end
		local homeR = col == "w" and 1 or 8
		if r == homeR and c == 5 and not isSquareAttacked(board, homeR, 5, enemy) then
			local kRight = col == "w" and st.castling.wK or st.castling.bK
			local qRight = col == "w" and st.castling.wQ or st.castling.bQ
			if kRight and not board[homeR][6] and not board[homeR][7]
				and board[homeR][8] and board[homeR][8].type == "r" and board[homeR][8].color == col
				and not isSquareAttacked(board, homeR, 6, enemy) and not isSquareAttacked(board, homeR, 7, enemy) then
				table.insert(out, { fromR = homeR, fromC = 5, toR = homeR, toC = 7, castle = "K" })
			end
			if qRight and not board[homeR][4] and not board[homeR][3] and not board[homeR][2]
				and board[homeR][1] and board[homeR][1].type == "r" and board[homeR][1].color == col
				and not isSquareAttacked(board, homeR, 4, enemy) and not isSquareAttacked(board, homeR, 3, enemy) then
				table.insert(out, { fromR = homeR, fromC = 5, toR = homeR, toC = 3, castle = "Q" })
			end
		end
	end
	return out
end

function Chess.apply(st, m)
	local ns = Chess.cloneMeta(st)
	local b = ns.board
	local p = b[m.fromR][m.fromC]
	if not p then return ns end

	local target = b[m.toR][m.toC]
	local isCapture = target ~= nil

	if p.type == "p" and st.ep and m.toR == st.ep.r and m.toC == st.ep.c and not target then
		b[m.fromR][m.toC] = nil
		isCapture = true
	end

	b[m.fromR][m.fromC] = nil

	if p.type == "k" and math.abs(m.toC - m.fromC) == 2 then
		if m.toC == 7 then
			b[m.fromR][6] = b[m.fromR][8]
			b[m.fromR][8] = nil
		elseif m.toC == 3 then
			b[m.fromR][4] = b[m.fromR][1]
			b[m.fromR][1] = nil
		end
	end

	if p.type == "p" and (m.toR == 8 or m.toR == 1) then
		p.type = (m.promo and VALID_PROMO[m.promo]) and m.promo or "q"
	end
	b[m.toR][m.toC] = p

	if p.type == "k" then
		if p.color == "w" then ns.castling.wK = false; ns.castling.wQ = false
		else ns.castling.bK = false; ns.castling.bQ = false end
	end
	if (m.fromR == 1 and m.fromC == 1) or (m.toR == 1 and m.toC == 1) then ns.castling.wQ = false end
	if (m.fromR == 1 and m.fromC == 8) or (m.toR == 1 and m.toC == 8) then ns.castling.wK = false end
	if (m.fromR == 8 and m.fromC == 1) or (m.toR == 8 and m.toC == 1) then ns.castling.bQ = false end
	if (m.fromR == 8 and m.fromC == 8) or (m.toR == 8 and m.toC == 8) then ns.castling.bK = false end

	if p.type == "p" and math.abs(m.toR - m.fromR) == 2 then
		ns.ep = { r = (m.fromR + m.toR) / 2, c = m.fromC }
	else
		ns.ep = nil
	end

	ns.halfmove = (p.type == "p" or isCapture) and 0 or (ns.halfmove + 1)
	ns.turn = st.turn == "w" and "b" or "w"
	ns.ply = (st.ply or 0) + 1
	return ns
end

function Chess.legals(st)
	local out = {}
	for r = 1, 8 do for c = 1, 8 do
		local p = st.board[r][c]
		if p and p.color == st.turn then
			for _, m in ipairs(Chess.pseudo(st, r, c)) do
				if not Chess.inCheck(Chess.apply(st, m).board, st.turn) then
					table.insert(out, m)
				end
			end
		end
	end end
	return out
end

function Chess.isLegalMove(st, mv)
	if not mv then return false end
	local piece = st.board[mv.fromR] and st.board[mv.fromR][mv.fromC]
	if not piece or piece.color ~= st.turn then return false end
	for _, legal in ipairs(Chess.legals(st)) do
		if legal.fromR == mv.fromR and legal.fromC == mv.fromC and legal.toR == mv.toR and legal.toC == mv.toC then
			return true
		end
	end
	return false
end

function Chess.toFen(st)
	local rows = {}
	for r = 8, 1, -1 do
		local empty, line = 0, {}
		for c = 1, 8 do
			local p = st.board[r][c]
			if not p then
				empty += 1
			else
				if empty > 0 then table.insert(line, tostring(empty)); empty = 0 end
				table.insert(line, p.color == "w" and string.upper(p.type) or p.type)
			end
		end
		if empty > 0 then table.insert(line, tostring(empty)) end
		table.insert(rows, table.concat(line))
	end

	local cStr = ""
	if st.castling.wK then cStr ..= "K" end
	if st.castling.wQ then cStr ..= "Q" end
	if st.castling.bK then cStr ..= "k" end
	if st.castling.bQ then cStr ..= "q" end
	if cStr == "" then cStr = "-" end

	local epStr = st.ep and Chess.sq(st.ep.r, st.ep.c) or "-"
	local fullmove = math.max(1, math.floor((st.ply or 0) / 2) + 1)
	return string.format("%s %s %s %s %d %d", table.concat(rows, "/"), st.turn, cStr, epStr, st.halfmove or 0, fullmove)
end

function Chess.bestFallback(st)
	local col = st.turn
	local enemy = col == "w" and "b" or "w"
	local legals = Chess.legals(st)
	if #legals == 0 then
		return nil, Chess.inCheck(st.board, col) and "MATE" or "TABLAS"
	end
	local best, bestScore, bestTag = legals[1], -1e9, "Táctica"
	for _, m in ipairs(legals) do
		local ns = Chess.apply(st, m)
		local chk = Chess.inCheck(ns.board, enemy)
		local eMoves = Chess.legals(ns)
		if chk and #eMoves == 0 then return m, "#1" end

		local score = 0
		for r = 1, 8 do for c = 1, 8 do
			local p = ns.board[r][c]
			if p then score += (p.color == col and 1 or -1) * (PIECE_VAL[p.type] or 0) end
		end end
		local tag = "Posición"
		if chk then
			score += 180
			tag = "Jaque"
		elseif st.board[m.toR][m.toC] then
			tag = "Captura"
		end
		if score > bestScore then
			bestScore, best, bestTag = score, m, tag
		end
	end
	return best, bestTag
end

local function httpGet(url)
	local req = (type(request) == "function" and request)
		or (type(http_request) == "function" and http_request)
		or (syn and type(syn.request) == "function" and syn.request)
	if req then
		local ok, res = pcall(req, { Url = url, Method = "GET" })
		if ok and res and res.StatusCode == 200 and type(res.Body) == "string" then return res.Body end
	end
	local ok, body = pcall(function() return HttpService:GetAsync(url, true) end)
	return ok and body or nil
end

local function queryBestMove(st, depth)
	local fen = Chess.toFen(st)
	local url = string.format("https://stockfish.online/api/s/v2.php?fen=%s&depth=%d", HttpService:UrlEncode(fen), depth)
	local raw = httpGet(url)
	if raw then
		local ok, data = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(data) == "table" and data.success and type(data.bestmove) == "string" then
			local uci = string.match(data.bestmove, "bestmove%s+([a-h][1-8][a-h][1-8][qrbn]?)")
			if uci then
				local mv = Chess.parseUci(uci)
				if mv and Chess.isLegalMove(st, mv) then
					local mateTag = (type(data.mate) == "number" and data.mate ~= 0) and ("#" .. tostring(math.abs(data.mate))) or ""
					return mv, uci, mateTag, "Stockfish d" .. tostring(depth)
				end
			end
		end
	end
	local mv, tag = Chess.bestFallback(st)
	if mv and Chess.isLegalMove(st, mv) then
		return mv, Chess.sq(mv.fromR, mv.fromC) .. Chess.sq(mv.toR, mv.toC), string.sub(tag, 1, 1) == "#" and tag or "", "Local (" .. tag .. ")"
	end
	return nil
end

--// Estado global
local State = {
	Game = Chess.newState(),
	MyColor = "w",
	ColorSource = "Preguntar",
	AskColorOnMatch = true,
	PromptedMatchId = nil,
	AutoResetOnEnd = false,
	MatchId = nil,
	InMatch = false,
	LastMoveAt = 0,
	AutoSync = true,
	OnlyMyTurn = true,
	ShowArrow = true,
	Depth = 12,
	Suggested = nil,
	SuggestedUci = "",
	MateTag = "",
	EngineLabel = "Esperando partida",
	Busy = false,
	PendingCompute = false,
	Orientation = detectOrientation(),
	LastEndResetAt = 0,
	LastEndSignature = "",
	PendingResetToken = 0,
	GameEnded = false,
	LastComputeFailAt = 0,
}

local onUiRefresh = nil
local W = nil
local boardHolderRef = nil
local thinkBestMove = nil
local drawArrow = nil

local function isInActiveMatch()
	if State.InMatch and (State.Game.ply > 0 or State.MatchId ~= nil) then
		return true
	end
	if State.InMatch and (os.clock() - State.LastMoveAt) < 600 then
		return true
	end
	return false
end

local function boardToScreen(r, c, orient)
	local prof = Profiles[orient or detectOrientation()]
	local fracX = State.MyColor == "w" and ((c - 0.5) / 8) or ((8.5 - c) / 8)
	local fracY = State.MyColor == "w" and ((8.5 - r) / 8) or ((r - 0.5) / 8)
	local off = prof.offset or Vector2.zero
	return Vector2.new(prof.tl.X + off.X + prof.w * fracX, prof.tl.Y + off.Y + prof.h * fracY)
end

--// Overlay flecha simple (limpieza de instancias previas incluida)
local playerGui = localPlayer:WaitForChild("PlayerGui")
local oldOverlay = playerGui:FindFirstChild("ObsidianChessOverlay")
if oldOverlay then
	oldOverlay:Destroy()
end

local overlayGui = Instance.new("ScreenGui")
overlayGui.Name = "ObsidianChessOverlay"
overlayGui.ResetOnSpawn = false
overlayGui.IgnoreGuiInset = true
overlayGui.DisplayOrder = 40
overlayGui.Parent = playerGui

local arrowLine = Instance.new("Frame")
arrowLine.AnchorPoint = Vector2.new(0.5, 0.5)
arrowLine.BorderSizePixel = 0
arrowLine.BackgroundColor3 = Color3.fromRGB(90, 220, 255)
arrowLine.BackgroundTransparency = 0.2
arrowLine.Visible = false
arrowLine.Parent = overlayGui
Instance.new("UICorner", arrowLine).CornerRadius = UDim.new(1, 0)

local fromDot = Instance.new("Frame")
fromDot.AnchorPoint = Vector2.new(0.5, 0.5)
fromDot.Size = UDim2.fromOffset(12, 12)
fromDot.BorderSizePixel = 0
fromDot.BackgroundColor3 = Color3.fromRGB(90, 220, 255)
fromDot.Visible = false
fromDot.Parent = overlayGui
Instance.new("UICorner", fromDot).CornerRadius = UDim.new(1, 0)

local toDot = Instance.new("Frame")
toDot.AnchorPoint = Vector2.new(0.5, 0.5)
toDot.Size = UDim2.fromOffset(16, 16)
toDot.BorderSizePixel = 0
toDot.BackgroundColor3 = Color3.fromRGB(40, 230, 150)
toDot.Visible = false
toDot.Parent = overlayGui
Instance.new("UICorner", toDot).CornerRadius = UDim.new(1, 0)

drawArrow = function()
	if not State.ShowArrow or not State.Suggested then
		arrowLine.Visible = false
		fromDot.Visible = false
		toDot.Visible = false
		return
	end
	local p1 = boardToScreen(State.Suggested.fromR, State.Suggested.fromC)
	local p2 = boardToScreen(State.Suggested.toR, State.Suggested.toC)
	local delta = p2 - p1
	local dist = delta.Magnitude
	arrowLine.Position = UDim2.fromOffset((p1.X + p2.X) * 0.5, (p1.Y + p2.Y) * 0.5)
	arrowLine.Size = UDim2.fromOffset(math.max(dist, 2), 6)
	arrowLine.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	fromDot.Position = UDim2.fromOffset(p1.X, p1.Y)
	toDot.Position = UDim2.fromOffset(p2.X, p2.Y)
	arrowLine.Visible = true
	fromDot.Visible = true
	toDot.Visible = true
end

--// Selector flotante compacto al detectar partida (Blancas / Negras)
local colorPrompt = Instance.new("Frame")
colorPrompt.Name = "ColorPrompt"
colorPrompt.AnchorPoint = Vector2.new(0.5, 0)
colorPrompt.Position = UDim2.new(0.5, 0, 0.04, 0)
colorPrompt.Size = UDim2.fromOffset(256, 78)
colorPrompt.BackgroundColor3 = Color3.fromRGB(20, 26, 36)
colorPrompt.BorderSizePixel = 0
colorPrompt.Visible = false
colorPrompt.ZIndex = 50
colorPrompt.Parent = overlayGui
Instance.new("UICorner", colorPrompt).CornerRadius = UDim.new(0, 10)

local promptStroke = Instance.new("UIStroke")
promptStroke.Color = Color3.fromRGB(90, 220, 255)
promptStroke.Thickness = 1.5
promptStroke.Parent = colorPrompt

local promptTitle = Instance.new("TextLabel")
promptTitle.Size = UDim2.new(1, -16, 0, 28)
promptTitle.Position = UDim2.fromOffset(8, 6)
promptTitle.BackgroundTransparency = 1
promptTitle.Text = "Partida detectada: ¿qué color eres?"
promptTitle.TextColor3 = Color3.fromRGB(235, 245, 255)
promptTitle.TextSize = 13
promptTitle.Font = Enum.Font.GothamBold
promptTitle.ZIndex = 51
promptTitle.Parent = colorPrompt

local btnWhite = Instance.new("TextButton")
btnWhite.Size = UDim2.fromOffset(114, 30)
btnWhite.Position = UDim2.fromOffset(10, 40)
btnWhite.BackgroundColor3 = Color3.fromRGB(235, 240, 248)
btnWhite.TextColor3 = Color3.fromRGB(18, 22, 28)
btnWhite.Text = "Blancas"
btnWhite.TextSize = 13
btnWhite.Font = Enum.Font.GothamBold
btnWhite.BorderSizePixel = 0
btnWhite.ZIndex = 51
btnWhite.Parent = colorPrompt
Instance.new("UICorner", btnWhite).CornerRadius = UDim.new(0, 7)

local btnBlack = Instance.new("TextButton")
btnBlack.Size = UDim2.fromOffset(114, 30)
btnBlack.Position = UDim2.fromOffset(132, 40)
btnBlack.BackgroundColor3 = Color3.fromRGB(45, 52, 66)
btnBlack.TextColor3 = Color3.fromRGB(240, 245, 255)
btnBlack.Text = "Negras"
btnBlack.TextSize = 13
btnBlack.Font = Enum.Font.GothamBold
btnBlack.BorderSizePixel = 0
btnBlack.ZIndex = 51
btnBlack.Parent = colorPrompt
Instance.new("UICorner", btnBlack).CornerRadius = UDim.new(0, 7)

local function chooseMatchColor(col)
	State.MyColor = (col == "b") and "b" or "w"
	State.ColorSource = "Manual"
	colorPrompt.Visible = false
	drawArrow()
	if onUiRefresh then onUiRefresh() end
	if W and W.Notify then
		W:Notify({
			Title = "Color fijado",
			Content = (State.MyColor == "w" and "Blancas" or "Negras") .. " para esta partida",
			Type = "info",
			Duration = 2.0,
		})
	end
	if thinkBestMove then
		thinkBestMove(true)
	end
end

btnWhite.MouseButton1Click:Connect(function() chooseMatchColor("w") end)
btnBlack.MouseButton1Click:Connect(function() chooseMatchColor("b") end)

local function promptColorForMatch(matchId)
	if not State.AskColorOnMatch then return end
	local idKey = tostring(matchId or "default")
	if State.PromptedMatchId == idKey then return end
	State.PromptedMatchId = idKey
	colorPrompt.Visible = true
	if W and W.Notify then
		W:Notify({
			Title = "Nueva partida",
			Content = "Elige Blancas o Negras arriba",
			Type = "info",
			Duration = 3.0,
		})
	end
end

--// [Fix 13] attachBoardHolder con retry
local function attachBoardHolder()
	task.spawn(function()
		for _ = 1, 20 do
			local pg = localPlayer:FindFirstChild("PlayerGui")
			if pg then
				local found = pg:FindFirstChild("BoardHolder", true) or pg:FindFirstChild("ChessBoard", true)
				if found then
					boardHolderRef = found
					return
				end
			end
			task.wait(0.5)
		end
	end)
end
attachBoardHolder()

local function cancelPendingReset()
	State.PendingResetToken += 1
end

local function resetMatch(notifyReason, keepInMatch)
	cancelPendingReset()
	State.Game = Chess.newState()
	State.MatchId = nil
	State.PromptedMatchId = nil
	State.InMatch = keepInMatch == true
	State.Suggested = nil
	State.SuggestedUci = ""
	State.MateTag = ""
	State.EngineLabel = State.InMatch and "Listo" or "Esperando partida"
	State.GameEnded = false
	State.LastEndSignature = ""
	State.Busy = false
	State.PendingCompute = false
	colorPrompt.Visible = false
	drawArrow()
	if onUiRefresh then onUiRefresh() end
	if notifyReason and W and W.Notify then
		W:Notify({ Title = "Nueva partida", Content = notifyReason, Type = "info", Duration = 2.0 })
	end
end

--// Auto-reset deshabilitado para evitar falsos positivos en mitad de partida
local function triggerEndReset(_sourceLabel, _signature)
	return
end

--// [Fix 5] thinkBestMove con cola + reintento suave si falla API
thinkBestMove = function(forceRetry)
	if not isInActiveMatch() then
		State.Suggested, State.SuggestedUci, State.MateTag = nil, "", ""
		State.EngineLabel = "Esperando partida"
		drawArrow()
		if onUiRefresh then onUiRefresh() end
		return
	end
	if State.OnlyMyTurn and State.Game.turn ~= State.MyColor then
		State.Suggested, State.SuggestedUci, State.MateTag = nil, "", ""
		drawArrow()
		if onUiRefresh then onUiRefresh() end
		return
	end
	if State.Busy then
		State.PendingCompute = true
		return
	end
	State.Busy = true
	State.PendingCompute = false
	local snapshot = Chess.cloneMeta(State.Game)
	local snapPly = snapshot.ply
	task.spawn(function()
		local mv, uci, mateTag, src = queryBestMove(snapshot, State.Depth)
		State.Busy = false
		if not State.PendingCompute and State.Game.ply == snapPly and isInActiveMatch() then
			if mv and Chess.isLegalMove(State.Game, mv) then
				State.Suggested, State.SuggestedUci, State.MateTag, State.EngineLabel = mv, uci, mateTag or "", src
				State.LastComputeFailAt = 0
			else
				State.Suggested, State.SuggestedUci, State.MateTag = nil, "", ""
				State.EngineLabel = "Reintentando..."
				local now = os.clock()
				if not forceRetry and (now - State.LastComputeFailAt) > 2.5 then
					State.LastComputeFailAt = now
					task.delay(1.2, function()
						if State.Game.ply == snapPly and not State.Suggested and not State.Busy and isInActiveMatch() then
							thinkBestMove(true)
						end
					end)
				else
					State.EngineLabel = "Local listo"
				end
			end
			drawArrow()
			if onUiRefresh then onUiRefresh() end
		end
		if State.PendingCompute then
			State.PendingCompute = false
			thinkBestMove()
		end
	end)
end

--// Ancla 100% pasiva por UUID de partida (sin tocar __namecall)
local function isChessRemote(inst)
	if not inst or not inst:IsA("RemoteEvent") then return false end
	local folder = ReplicatedStorage:FindFirstChild("Chess")
	return folder ~= nil and inst:IsDescendantOf(folder)
end

local function handleIncomingMovePayload(payload)
	if not State.AutoSync or type(payload) ~= "table" then return end

	local incomingId = payload.id or payload.matchId or payload.gameId or payload.roomId
	local pType = string.lower(tostring(payload.type or ""))

	if pType == "match_start" or pType == "start" or pType == "new_game" then
		if incomingId then
			local idStr = tostring(incomingId)
			resetMatch(nil, true)
			State.MatchId = idStr
			State.LastMoveAt = os.clock()
			promptColorForMatch(idStr)
		end
		return
	end

	if pType == "game_over" or pType == "gameover" or pType == "end" or pType == "match_end" or payload.gameOver == true then
		return
	end

	if payload.type ~= "move" or type(payload.uci) ~= "string" then return end
	if not incomingId then return end

	local idStr = tostring(incomingId)
	local plyNum = type(payload.ply) == "number" and payload.ply or nil
	local isNewMatch = false

	if State.MatchId ~= nil and State.MatchId ~= idStr then
		if plyNum == 1 then
			resetMatch("Nueva partida detectada", true)
			State.MatchId = idStr
			isNewMatch = true
		else
			return
		end
	elseif State.MatchId == nil then
		State.MatchId = idStr
		isNewMatch = true
	end

	cancelPendingReset()
	State.GameEnded = false
	State.InMatch = true
	State.LastMoveAt = os.clock()

	if plyNum == 1 and State.Game.ply > 0 then
		State.Game = Chess.newState()
		isNewMatch = true
	end

	if isNewMatch or (plyNum == 1 and State.PromptedMatchId ~= idStr) then
		promptColorForMatch(idStr)
	end

	if plyNum then
		if plyNum <= State.Game.ply then return end
		if plyNum > State.Game.ply + 1 then
			State.Game.ply = plyNum - 1
		end
	end

	local mv = Chess.parseUci(payload.uci)
	if mv and Chess.isLegalMove(State.Game, mv) then
		State.Game = Chess.apply(State.Game, mv)
		State.Suggested, State.SuggestedUci, State.MateTag = nil, "", ""
		drawArrow()
		if onUiRefresh then onUiRefresh() end
		thinkBestMove()
	else
		State.EngineLabel = "Sync ajustando..."
		if onUiRefresh then onUiRefresh() end
		thinkBestMove(true)
	end
end

--// Hook pasivo OnClientEvent en toda la jerarquía de ReplicatedStorage.Chess
local hooked = {}
local function hookChess()
	local folder = ReplicatedStorage:FindFirstChild("Chess")
	if not folder then return end
	for _, desc in ipairs(folder:GetDescendants()) do
		if desc:IsA("RemoteEvent") and not hooked[desc] then
			hooked[desc] = true
			desc.OnClientEvent:Connect(function(payload)
				handleIncomingMovePayload(payload)
			end)
		end
	end
end

hookChess()
ReplicatedStorage.DescendantAdded:Connect(function(inst)
	if inst.Name == "Chess" or isChessRemote(inst) then
		hookChess()
	end
end)

--// Integración con ObsidianUI en ventana compacta (sin KeySystem)
W = Obsidian:CreateWindow({
	Title = "ObsidianChess",
	Subtitle = "Stockfish + Motor 8x8",
	Size = Vector2.new(640, 440),
	Theme = "Hielo",
	Loading = {
		Style = "Obsidiana",
		Title = "ObsidianChess",
		Subtitle = "Iniciando motor y sincronía...",
		Duration = 1.6,
	},
})

W:Set("Fullscreen", false)
W:Set("Scale", 0.85)
W:Set("HUD", false)

--// Silenciar sonidos de clicks de ObsidianUI (sin tocar lógica)
pcall(function()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then return end
	for _, gui in ipairs(pg:GetChildren()) do
		if gui:IsA("ScreenGui") and (string.find(string.lower(gui.Name), "obsidian") or gui == overlayGui) then
			for _, s in ipairs(gui:GetDescendants()) do
				if s:IsA("Sound") then
					s.Volume = 0
				end
			end
		end
	end
	if type(hookmetamethod) == "function" then
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
			if getnamecallmethod() == "Play" and typeof(self) == "Instance" and self:IsA("Sound") then
				local anc = self:FindFirstAncestorWhichIsA("ScreenGui")
				if anc and string.find(string.lower(anc.Name), "obsidian") then
					return
				end
			end
			return oldNamecall(self, ...)
		end)
	end
end)

local tabMain = W:Tab({ Title = "Partida", Icon = "zap", Badge = "v2" })
tabMain:Section("Estado del motor")

local statusLabel = tabMain:Paragraph({
	Title = "Esperando partida",
	Content = "Color: Preguntar | Turno: Blancas | Jugada: —",
})

--// Consola simple en pestaña (sin alterar lógica del motor)
local consoleLines = {}
local consoleParagraph = nil
local function pushConsoleLog(msg)
	table.insert(consoleLines, string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg)))
	if #consoleLines > 40 then
		table.remove(consoleLines, 1)
	end
	if consoleParagraph and consoleParagraph.Set then
		pcall(function()
			consoleParagraph:Set({ Title = "Consola", Content = table.concat(consoleLines, "\n") })
		end)
	end
end

onUiRefresh = function()
	local myTxt = State.MyColor == "w" and "Blancas" or "Negras"
	local turnTxt = State.Game.turn == "w" and "Blancas" or "Negras"
	local matchTxt = isInActiveMatch() and "En partida" or "Lobby"
	local mvTxt = State.SuggestedUci ~= "" and (State.SuggestedUci .. (State.MateTag ~= "" and (" " .. State.MateTag) or "")) or "—"
	local statusText = string.format("%s [%s]  •  Tú: %s (%s)  •  Turno: %s  •  Ply: %d  •  Sugerencia: %s", State.EngineLabel, matchTxt, myTxt, State.ColorSource, turnTxt, State.Game.ply, mvTxt)
	if W.Notify and State.MateTag ~= "" then
		W:Notify({ Title = "Mate detectado", Content = mvTxt, Type = "ok", Duration = 3 })
	end
	if statusLabel then
		_G.ObsidianChessStatus = statusText
	end
	pushConsoleLog(statusText)
end

local tabConsole = W:Tab({ Title = "Consola", Icon = "terminal" })
consoleParagraph = tabConsole:Paragraph({
	Title = "Consola",
	Content = "Esperando logs...",
})
tabConsole:Button({
	Title = "Limpiar consola",
	Callback = function()
		table.clear(consoleLines)
		pushConsoleLog("Consola limpia.")
	end,
})

tabMain:Toggle({
	Title = "Preguntar color al detectar partida",
	Value = State.AskColorOnMatch,
	Callback = function(v)
		State.AskColorOnMatch = v
		if not v then colorPrompt.Visible = false end
	end,
})

tabMain:Toggle({
	Title = "Auto-reiniciar al terminar",
	Value = State.AutoResetOnEnd,
	Callback = function(v)
		State.AutoResetOnEnd = v
		if not v then cancelPendingReset() end
	end,
})

tabMain:Segmented({
	Title = "Color de esta partida",
	Values = { "Blancas", "Negras" },
	Value = (State.MyColor == "b") and "Negras" or "Blancas",
	Callback = function(v)
		chooseMatchColor((v == "Negras") and "b" or "w")
	end,
})

tabMain:Stepper({
	Title = "Profundidad Stockfish",
	Min = 6, Max = 16, Step = 1, Value = State.Depth,
	Callback = function(v)
		State.Depth = v
		thinkBestMove()
	end,
})

tabMain:Toggle({
	Title = "Auto-Sync (OnClientEvent)",
	Value = State.AutoSync,
	Callback = function(v) State.AutoSync = v end,
})

tabMain:Toggle({
	Title = "Solo en mi turno",
	Value = State.OnlyMyTurn,
	Callback = function(v)
		State.OnlyMyTurn = v
		thinkBestMove()
	end,
})

tabMain:Toggle({
	Title = "Mostrar flecha en tablero",
	Value = State.ShowArrow,
	Callback = function(v)
		State.ShowArrow = v
		drawArrow()
	end,
})

tabMain:Section("Acciones")
tabMain:AsyncButton({
	Title = "Calcular mejor jugada",
	Callback = function()
		State.InMatch = true
		State.GameEnded = false
		State.LastMoveAt = os.clock()
		thinkBestMove(true)
	end,
})

tabMain:Button({
	Title = "Reiniciar partida",
	Icon = "sparkles",
	Callback = function()
		resetMatch("Estado interno en posición inicial.", true)
		promptColorForMatch("manual_" .. tostring(math.floor(os.clock())))
	end,
})

W:QuickAction({
	Icon = "zap",
	Title = "Calculando...",
	Callback = function()
		State.InMatch = true
		State.GameEnded = false
		State.LastMoveAt = os.clock()
		thinkBestMove(true)
	end,
})
W:QuickAction({
	Icon = "sparkles",
	Title = "Reinicio",
	Callback = function()
		resetMatch("Reinicio manual.", true)
		promptColorForMatch("manual_" .. tostring(math.floor(os.clock())))
	end,
})

W:SettingsTab()

RunService.RenderStepped:Connect(function()
	local newOrient = detectOrientation()
	if newOrient ~= State.Orientation then
		State.Orientation = newOrient
		drawArrow()
	end
end)