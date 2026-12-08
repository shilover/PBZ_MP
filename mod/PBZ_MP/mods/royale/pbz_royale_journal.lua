-- Durable scalar-record journal. No Lua source is ever loaded from disk.
-- Callers MUST persist an intent before mutation, reconcile an intent after
-- restart, then persist its receipt. This module never executes/retries effects.
-- One writer owns each path. Do not delete both slots or share across processes.
-- io.flush/close cannot promise power-loss fsync; storage may supply stronger I/O.
local function factory(opts)
    opts = opts or {}
    local base = assert(type(opts.path) == "string" and opts.path ~= "" and opts.path, "journal path required")
    local max_receipts = opts.max_receipts or 256
    local max_records = opts.max_records or 4096
    local max_bytes = opts.max_bytes or 8388608
    assert(type(max_receipts) == "number" and max_receipts >= 1 and max_receipts % 1 == 0, "invalid receipt limit")
    assert(type(max_records) == "number" and max_records >= max_receipts and max_records % 1 == 0, "invalid record limit")
    assert(type(max_bytes) == "number" and max_bytes >= 1024 and max_bytes % 1 == 0, "invalid byte limit")
    local storage = opts.storage or {
        read = function(path)
            local f, err, code = io.open(path, "rb")
            if not f then
                if code == 2 then return nil end
                return nil, err or "open failed"
            end
            local text, re = f:read(max_bytes + 1)
            local closed, ce = f:close()
            if not text or not closed then return nil, re or ce or "read/close failed" end
            return text
        end,
        write = function(path, text)
            local f, err = io.open(path, "wb")
            if not f then return nil, err end
            local wrote, we = f:write(text)
            local flushed, fe = f:flush()
            local closed, ce = f:close()
            if not wrote or not flushed or not closed then return nil, we or fe or ce or "write failed" end
            return true
        end,
    }
    assert(type(storage.read) == "function" and type(storage.write) == "function", "invalid storage")
    local J, entries, generation, fault, loaded = {}, {}, 0, nil, false
    local function copy(t)
        local out = {}
        for k, v in pairs(t) do out[k] = v end
        return out
    end
    local function fail(err)
        fault = tostring(err)
        return nil, fault
    end
    local function hex(s)
        return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
    end
    local function unhex(s)
        if #s % 2 ~= 0 or s:find("[^0-9a-f]") then error("invalid hex") end
        return (s:gsub("..", function(c) return string.char(tonumber(c, 16)) end))
    end
    local function uint(s)
        if not s or not s:match("^%d+$") or (#s > 1 and s:sub(1, 1) == "0") then error("invalid integer") end
        local n = tonumber(s)
        if not n or n > 9007199254740990 or n % 1 ~= 0 then error("integer overflow") end
        return n
    end
    local function scalar(v)
        local t = type(v)
        if t == "string" then return "s", hex(v) end
        if t == "boolean" then return "b", v and "1" or "0" end
        if t == "number" and v == v and v ~= math.huge and v ~= -math.huge then
            if math.type and math.type(v) == "integer" and (v > 9007199254740991 or v < -9007199254740991) then
                error("integer exceeds portable exact range; encode as string")
            end
            return "n", v == 0 and "0" or string.format("%.17g", v)
        end
        error("record values must be finite scalar data")
    end
    local function keys(t)
        local ks = {}
        for k in pairs(t) do
            if type(k) ~= "string" or k == "" then error("keys must be nonempty strings") end
            ks[#ks + 1] = k
        end
        table.sort(ks)
        return ks
    end
    local function encode(data)
        local lines = {}
        for _, id in ipairs(keys(data)) do
            local entry = data[id]
            local fields = keys(entry.record)
            if #fields > 4096 then error("too many record fields") end
            lines[#lines + 1] = "R " .. hex(id) .. " " .. entry.seq .. " " .. #fields
            for _, key in ipairs(fields) do
                local kind, value = scalar(entry.record[key])
                lines[#lines + 1] = "F " .. hex(key) .. " " .. kind .. " " .. value
            end
        end
        return table.concat(lines, "\n") .. (#lines > 0 and "\n" or "")
    end
    local function checksum(text)
        local a, b = 1, 0
        for i = 1, #text do
            a = (a + text:byte(i)) % 65521
            b = (b + a) % 65521
        end
        return string.format("%08x", b * 65536 + a)
    end
    local function pack(data, gen)
        local payload = encode(data)
        local signed = tostring(gen) .. "\n" .. payload
        local text = "PBZJ1 " .. gen .. " " .. #payload .. " " .. checksum(signed) .. "\n" .. payload
        if #text > max_bytes then error("journal exceeds byte limit") end
        return text
    end
    local function parse(text)
        if type(text) ~= "string" or #text > max_bytes then error("invalid journal size") end
        local gs, ls, sum, payload = text:match("^PBZJ1 (%d+) (%d+) ([0-9a-f]+)\n(.*)$")
        local gen, length = uint(gs), uint(ls)
        if #sum ~= 8 or #payload ~= length or checksum(gs .. "\n" .. payload) ~= sum then error("checksum/length mismatch") end
        local lines = {}
        for line in payload:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
        if payload ~= "" and payload:sub(-1) ~= "\n" then error("truncated record") end
        local data, i, count = {}, 1, 0
        while i <= #lines do
            local hid, sq, ct = lines[i]:match("^R ([0-9a-f]+) (%d+) (%d+)$")
            local id, seq, fields = unhex(hid or "!"), uint(sq), uint(ct)
            if id == "" or data[id] or seq > gen or fields > 4096 then error("invalid record") end
            local record = {}
            for _ = 1, fields do
                i = i + 1
                local hk, kind, value = (lines[i] or ""):match("^F ([0-9a-f]+) ([sbn]) (.*)$")
                local key = unhex(hk or "!")
                if key == "" or record[key] ~= nil then error("duplicate/invalid field") end
                if kind == "s" then value = unhex(value)
                elseif kind == "b" and (value == "0" or value == "1") then value = value == "1"
                elseif kind == "n" then
                    local n = tonumber(value)
                    if not n or n ~= n or n == math.huge or n == -math.huge or string.format("%.17g", n) ~= value then error("invalid number") end
                    value = n
                else error("invalid scalar") end
                record[key] = value
            end
            if type(record.phase) ~= "string" or record.phase == "" then error("phase required") end
            data[id] = {record = record, seq = seq}
            count, i = count + 1, i + 1
            if count > max_records then error("too many records") end
        end
        if encode(data) ~= payload then error("noncanonical payload") end
        return {data = data, gen = gen, text = text}
    end
    local function readslot(slot)
        local ok, text, err = pcall(storage.read, base .. "." .. slot)
        if not ok or err then return nil, "storage read: " .. tostring(err or text) end
        if text == nil then return nil end
        local parsed, value = pcall(parse, text)
        if not parsed then return nil, "corrupt slot " .. slot .. ": " .. tostring(value) end
        return value
    end
    local function persist(slot, text)
        local ok, result, err = pcall(storage.write, base .. "." .. slot, text)
        if not ok or result ~= true or err then return fail("storage write: " .. tostring(err or result)) end
        local got, re = readslot(slot)
        if not got or got.text ~= text then return fail(re or "readback mismatch") end
        return true
    end
    function J.load()
        if loaded then return not fault or nil, fault end
        loaded = true
        local a, ae = readslot(0)
        local b, be = readslot(1)
        local newest = (a and b and (a.gen >= b.gen and a or b)) or a or b
        if newest then entries, generation = newest.data, newest.gen end
        -- Never trust a stale fallback as a replay-safe view: the lost slot may
        -- contain the receipt for an already applied debit/credit.
        if ae or be then return fail(ae or be) end
        if (a and not b) or (b and not a) then return fail("missing journal slot; reconciliation required") end
        if a and b then
            if math.abs(a.gen - b.gen) > 1
                or (a.gen == b.gen and (a.gen ~= 0 or a.text ~= b.text or next(a.data) ~= nil))
                or (a.gen ~= b.gen and newest.gen % 2 ~= (newest == a and 0 or 1)) then
                return fail("inconsistent slot generations; reconciliation required")
            end
            return true
        end
        -- Bootstrap both copies before permitting the first mutation.
        local text = pack({}, 0)
        if not persist(0, text) then return nil, fault end
        if not persist(1, text) then return nil, fault end
        return true
    end
    function J.get(id)
        return entries[id] and copy(entries[id].record) or nil
    end
    function J.all()
        local out = {}
        for id, entry in pairs(entries) do out[id] = copy(entry.record) end
        return out
    end
    function J.healthy() return loaded and fault == nil end
    function J.error() return fault end
    function J.put(id, record)
        if fault then return nil, fault end
        if type(id) ~= "string" or id == "" or type(record) ~= "table" or getmetatable(record) ~= nil
            or type(record.phase) ~= "string" or record.phase == "" then return nil, "invalid record/id/phase" end
        local ok, encoded = pcall(function() return encode({[id] = {record = record, seq = 0}}) end)
        if not ok then return nil, tostring(encoded) end
        local old = entries[id]
        if old then
            local previous = encode({[id] = {record = old.record, seq = 0}})
            if encoded == previous then return true end
            if old.record.phase == "done" then return nil, "closed receipt is immutable" end
        end
        local next_gen, next_entries, done, count = generation + 1, {}, {}, 0
        if next_gen > 9007199254740990 then return fail("generation exhausted") end
        for key, entry in pairs(entries) do next_entries[key] = entry end
        next_entries[id] = {record = copy(record), seq = next_gen}
        for key, entry in pairs(next_entries) do
            count = count + 1
            if entry.record.phase == "done" then done[#done + 1] = {id = key, seq = entry.seq} end
        end
        table.sort(done, function(a, b) return a.seq < b.seq or (a.seq == b.seq and a.id < b.id) end)
        for i = 1, #done - max_receipts do next_entries[done[i].id], count = nil, count - 1 end
        if count > max_records then return nil, "unresolved record capacity reached" end
        local packed, text = pcall(pack, next_entries, next_gen)
        if not packed then return nil, tostring(text) end
        if not persist(next_gen % 2, text) then return nil, fault end
        entries, generation = next_entries, next_gen
        return true
    end
    J.load()
    return J
end
return factory
