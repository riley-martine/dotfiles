-- Picks English SDH, else full (non-forced) English; otherwise leaves mpv's choice.
-- SDH is often marked only by track title, not the hearing-impaired flag.
-- mpv 0.40's native mkv demuxer ignores FlagHearingImpaired (fixed upstream in mpv#16779).
local function is_sdh(t)
    if t["hearing-impaired"] then return true end
    local title = (t.title or ""):lower()
    return title:find("sdh") or title:find("hearing") or title:find("%f[%a]cc%f[%A]")
end

local function is_english(t)
    return t.lang == "eng" or t.lang == "en"
end

mp.register_event("file-loaded", function()
    local sdh, english
    for _, t in ipairs(mp.get_property_native("track-list")) do
        if t.type == "sub" and not t.forced then
            if is_sdh(t) and (t.lang == nil or is_english(t)) then
                sdh = sdh or t
            elseif is_english(t) then
                english = english or t
            end
        end
    end
    local pick = sdh or english
    if pick then mp.set_property_number("sid", pick.id) end
end)
