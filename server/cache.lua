Shepherd = Shepherd or {}

local Cache = {}
Cache.__index = Cache

function Cache.new(clock)
    return setmetatable({ entries = {}, clock = clock or Shepherd.Util.now }, Cache)
end

function Cache:get(key)
    local entry = self.entries[key]
    if not entry then
        return nil, false
    end
    if entry.expiresAt <= self.clock() then
        self.entries[key] = nil
        return nil, false
    end
    return entry.value, true
end

function Cache:set(key, value, ttlSeconds)
    if not ttlSeconds or ttlSeconds <= 0 then
        self.entries[key] = nil
        return
    end
    self.entries[key] = { value = value, expiresAt = self.clock() + ttlSeconds * 1000 }
end

function Cache:delete(key)
    self.entries[key] = nil
end

function Cache:deleteWhere(predicate)
    for key in pairs(self.entries) do
        if predicate(key) then
            self.entries[key] = nil
        end
    end
end

function Cache:clear()
    self.entries = {}
end

function Cache:sweep()
    local now = self.clock()
    for key, entry in pairs(self.entries) do
        if entry.expiresAt <= now then
            self.entries[key] = nil
        end
    end
end

function Cache:size()
    local count = 0
    for _ in pairs(self.entries) do
        count = count + 1
    end
    return count
end

Shepherd.Cache = Cache
