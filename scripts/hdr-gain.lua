local mp = require("mp")

-- ===== Default Parameters =====
local TARGET_PEAK = 1600.0
local DEFAULT_BASE = 2.80
local DEFAULT_HI = 3.3

-- ===== Temporal Envelope Parameters (seconds) =====
local PEAK_HOLD_SEC   = 7.0   -- Flat peak-hold duration on luminance drop
local PEAK_RISE_TAU   = 0.15  -- Fast rise smoothing constant
local PEAK_FALL_TAU   = 4.0   -- Slow decay constant after hold expires

local DAY_AVG_ON      = 7.0   -- HDR10+ scene-avg threshold for daytime (>= 7 nit)
local NIGHT_AVG_ON    = 4.0   -- HDR10+ scene-avg threshold for nighttime (<= 4 nit)
local DAY_HOLD_SEC    = 7.0   -- Daytime state hold duration on dark reverse-shots
local NIGHT_HOLD_SEC  = 5.5   -- Nighttime state hold duration on brief flashes/explosions
local SEEK_SETTLE_SEC = 0.15  -- Metadata settle window after seek

local base_gain = DEFAULT_BASE
local hi_boost = DEFAULT_HI
local scene_peak = TARGET_PEAK
local show_hud = false

-- Temporal state
local held_pq = 0.80310       -- nits_to_pq(1600.0)
local peak_hold_timer = 0.0
local day_lock = 0.0
local night_lock = 0.0
local dark_dur = 0.0
local bright_dur = 0.0
local need_reset = true
local seek_settle = 0.0

local last_sent = {
    base = nil,
    hi = nil,
    peak = nil,
    day = nil,
    night = nil,
    hud = nil,
}

-- ST.2084 (PQ) constants
local PQ_M1 = 0.1593017578125
local PQ_M2 = 78.84375
local PQ_C1 = 0.8359375
local PQ_C2 = 18.8515625
local PQ_C3 = 18.6875

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function nits_to_pq(nits)
    if not nits or nits <= 0.0 then return 0.0 end
    local y = clamp(nits / 10000.0, 0.0, 1.0) ^ PQ_M1
    return ((PQ_C1 + PQ_C2 * y) / (1.0 + PQ_C3 * y)) ^ PQ_M2
end

local function pq_to_nits(pq)
    if not pq or pq <= 0.0 then return 0.0 end
    if pq >= 1.0 then return 10000.0 end
    local p = pq ^ (1.0 / PQ_M2)
    local num = math.max(p - PQ_C1, 0.0)
    local den = math.max(PQ_C2 - PQ_C3 * p, 1e-6)
    return ((num / den) ^ (1.0 / PQ_M1)) * 10000.0
end

local function smooth_to(cur, target, dt, tau)
    if tau <= 0.0 then return target end
    local a = 1.0 - math.exp(-dt / tau)
    return cur + (target - cur) * a
end

local function get_vid_num(name)
    local v = mp.get_property_number("video-out-params/" .. name)
    if v ~= nil then return v end
    return mp.get_property_number("video-params/" .. name)
end

-- Read Dolby Vision max-pq-y and HDR10+ scene-max / scene-avg metadata
local function read_frame_meta()
    local dv_peak = nil
    local max_pq = get_vid_num("max-pq-y")
    if max_pq and max_pq > 0.001 then
        dv_peak = clamp(pq_to_nits(max_pq), 1.0, TARGET_PEAK)
    end

    local h10_peak = nil
    local mr = get_vid_num("scene-max-r")
    local mg = get_vid_num("scene-max-g")
    local mb = get_vid_num("scene-max-b")
    if (mr and mr > 0.1) or (mg and mg > 0.1) or (mb and mb > 0.1) then
        local y = 0.2627 * (mr or 0.0) + 0.6780 * (mg or 0.0) + 0.0593 * (mb or 0.0)
        if y > 1.0 then
            h10_peak = clamp(y, 1.0, TARGET_PEAK)
        end
    end

    local raw_peak = nil
    if dv_peak and h10_peak then
        raw_peak = math.max(dv_peak, h10_peak)
    elseif dv_peak then
        raw_peak = dv_peak
    elseif h10_peak then
        raw_peak = h10_peak
    else
        local sig_peak = get_vid_num("sig-peak")
        if sig_peak and sig_peak > 0.01 then
            raw_peak = clamp(sig_peak * 203.0, 1.0, TARGET_PEAK)
        else
            raw_peak = TARGET_PEAK
        end
    end

    local h10_avg = get_vid_num("scene-avg")
    if h10_avg and h10_avg <= 0.01 then
        h10_avg = nil
    end

    return raw_peak, h10_avg
end

local function apply_opts(force)
    local peak_q = math.floor(scene_peak * 10.0 + 0.5) / 10.0
    local day_q = math.floor(day_lock * 100.0 + 0.5) / 100.0
    local night_q = math.floor(night_lock * 100.0 + 0.5) / 100.0

    if not force
        and last_sent.base == base_gain
        and last_sent.hi == hi_boost
        and last_sent.peak == peak_q
        and last_sent.day == day_q
        and last_sent.night == night_q
        and last_sent.hud == show_hud then
        return
    end

    local opts = mp.get_property_native("glsl-shader-opts") or {}
    opts["hdr-boost/base_gain"] = string.format("%.2f", base_gain)
    opts["hdr-boost/hi_boost"] = string.format("%.2f", hi_boost)
    opts["hdr-boost/scene_peak"] = string.format("%.1f", peak_q)
    opts["hdr-boost/day_lock"] = string.format("%.2f", day_q)
    opts["hdr-boost/night_lock"] = string.format("%.2f", night_q)
    opts["hdr-boost/show_hud"] = show_hud and "1.0" or "0.0"
    mp.set_property_native("glsl-shader-opts", opts)

    last_sent.base = base_gain
    last_sent.hi = hi_boost
    last_sent.peak = peak_q
    last_sent.day = day_q
    last_sent.night = night_q
    last_sent.hud = show_hud
end

local function snap_to_current()
    local raw_peak, h10_avg = read_frame_meta()
    held_pq = nits_to_pq(raw_peak)
    scene_peak = raw_peak
    peak_hold_timer = 0.0
    dark_dur = 0.0
    bright_dur = 0.0

    if h10_avg and h10_avg >= DAY_AVG_ON then
        day_lock = 1.0
        night_lock = 0.0
    else
        day_lock = 0.0
        night_lock = 0.0
    end

    need_reset = false
    apply_opts(true)
end

local DT = 0.05

local function update_envelope()
    -- Wait for new frame metadata after seek before snapping state
    if need_reset then
        if seek_settle > 0.0 then
            seek_settle = seek_settle - DT
            return
        end
        snap_to_current()
        return
    end

    -- Freeze envelope while paused
    if mp.get_property_bool("pause") then
        return
    end

    local raw_peak, h10_avg = read_frame_meta()
    local raw_pq = nits_to_pq(raw_peak)

    -- 1. Peak-hold envelope (fast rise -> flat hold -> slow decay)
    if raw_pq >= held_pq - 0.015 then
        if raw_pq > held_pq then
            held_pq = smooth_to(held_pq, raw_pq, DT, PEAK_RISE_TAU)
        end
        peak_hold_timer = 0.0
    else
        peak_hold_timer = peak_hold_timer + DT
        if peak_hold_timer > PEAK_HOLD_SEC then
            held_pq = smooth_to(held_pq, raw_pq, DT, PEAK_FALL_TAU)
        end
    end
    scene_peak = clamp(pq_to_nits(held_pq), 1.0, TARGET_PEAK)

    -- 2. Bidirectional day/night hold state machine
    if h10_avg ~= nil then
        if h10_avg >= DAY_AVG_ON then
            bright_dur = bright_dur + DT
            dark_dur = 0.0
            if night_lock >= 0.5 then
                if bright_dur > NIGHT_HOLD_SEC then
                    night_lock = smooth_to(night_lock, 0.0, DT, 1.5)
                    day_lock = smooth_to(day_lock, 1.0, DT, 1.0)
                end
            else
                night_lock = smooth_to(night_lock, 0.0, DT, 0.4)
                day_lock = smooth_to(day_lock, 1.0, DT, 0.25)
            end
        elseif h10_avg <= NIGHT_AVG_ON then
            dark_dur = dark_dur + DT
            bright_dur = 0.0
            if day_lock > 0.05 then
                if dark_dur > DAY_HOLD_SEC then
                    day_lock = smooth_to(day_lock, 0.0, DT, 2.5)
                end
                if dark_dur > (DAY_HOLD_SEC + 2.5) then
                    night_lock = smooth_to(night_lock, 1.0, DT, 1.5)
                end
            else
                day_lock = 0.0
                if dark_dur > 2.5 then
                    night_lock = smooth_to(night_lock, 1.0, DT, 1.0)
                end
            end
        else
            -- Transition band (4 ~ 7 nit): hold state, decay slowly if idle
            bright_dur = math.max(0.0, bright_dur - DT * 0.5)
            if night_lock > 0.0 then
                dark_dur = math.max(0.0, dark_dur - DT * 0.5)
                if dark_dur <= 0.0 then
                    night_lock = smooth_to(night_lock, 0.0, DT, 2.5)
                end
            end
        end
    else
        -- Fallback for non-HDR10+ sources
        night_lock = 0.0
        local peak_ratio = scene_peak / math.max(raw_peak, 1.0)
        local fallback_day = (scene_peak >= 350.0 and peak_ratio >= 1.50) and 0.65 or 0.0
        day_lock = smooth_to(day_lock, fallback_day, DT, 0.35)
    end

    day_lock = clamp(day_lock, 0.0, 1.0)
    night_lock = clamp(night_lock, 0.0, 1.0)
    apply_opts(false)
end

-- ===== Script Messages (bound in input.conf) =====
mp.register_script_message("hdr-base-add", function(delta)
    local d = tonumber(delta) or 0
    base_gain = clamp(math.floor((base_gain + d) * 100 + 0.5) / 100, 1.0, 3.0)
    apply_opts(true)
    mp.osd_message(string.format("HDR 暗场基准: %.2fx | 高光拉伸: %.2fx", base_gain, hi_boost), 1.5)
end)

mp.register_script_message("hdr-gain-add", function(delta)
    local d = tonumber(delta) or 0
    hi_boost = clamp(math.floor((hi_boost + d) * 100 + 0.5) / 100, 1.0, 5.0)
    apply_opts(true)
    mp.osd_message(string.format("HDR 暗场基准: %.2fx | 高光拉伸: %.2fx", base_gain, hi_boost), 1.5)
end)

mp.register_script_message("hdr-gain-reset", function()
    base_gain = DEFAULT_BASE
    hi_boost = DEFAULT_HI
    apply_opts(true)
    mp.osd_message(string.format("HDR 参数已重置 (基准 %.2fx / 高光 %.2fx)", base_gain, hi_boost), 1.5)
end)

mp.register_script_message("hdr-hud-toggle", function()
    show_hud = not show_hud
    apply_opts(true)
    mp.osd_message("HDR 监控 HUD: " .. (show_hud and "开" or "关"), 1.2)
end)

mp.register_event("file-loaded", function()
    day_lock = 0.0
    night_lock = 0.0
    need_reset = true
    seek_settle = SEEK_SETTLE_SEC
end)

mp.register_event("seek", function()
    day_lock = 0.0
    night_lock = 0.0
    need_reset = true
    seek_settle = SEEK_SETTLE_SEC
end)

mp.add_periodic_timer(DT, update_envelope)
