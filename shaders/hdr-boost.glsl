//!PARAM base_gain
//!DESC Dark-Scene Pivot & Shadow Lift
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 3.0
1.0

//!PARAM hi_boost
//!DESC Highlight Spline Expansion
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 5.0
1.0

//!PARAM scene_peak
//!DESC Current Scene Input Peak in Nits (Peak-Held by Lua)
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 1600.0
1600.0

//!PARAM day_lock
//!DESC Temporal Daytime Hold Weight from Lua (0..1)
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.0

//!PARAM night_lock
//!DESC Temporal Nighttime Hold Weight from Lua (0..1)
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.0

//!PARAM show_hud
//!DESC Show Real-Time GPU Mapping HUD
//!TYPE DYNAMIC float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.0

//!HOOK OUTPUT
//!BIND HOOKED
//!SAVE LUMA_GRID
//!WIDTH 32
//!HEIGHT 18
//!COMPONENTS 4
//!DESC Pre-Filtered 32x18 Active Area Luma Grid

vec4 hook() {
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;

    float s_ref = clamp(scene_peak, 1.0, 1600.0);
    float bright_thr = min(120.0, max(s_ref * 0.25, 35.0));

    float yn_ref = pow(clamp(s_ref / 10000.0, 0.0, 1.0), m1);
    float x_ref = pow((c1 + c2 * yn_ref) / (1.0 + c3 * yn_ref), m2);
    float top_pq_thr = x_ref - 0.055;

    float du = 0.90 / 32.0;
    float dv = 0.76 / 18.0;
    float u0 = 0.05 + HOOKED_pos.x * 0.90;
    float v0 = 0.12 + HOOKED_pos.y * 0.76;

    float sum_pq = 0.0;
    float sum_bw = 0.0;
    float sum_tw = 0.0;
    float sum_bpq = 0.0;

    for (int oy = -1; oy <= 1; oy++) {
        float v = v0 + float(oy) * (dv / 3.0);
        for (int ox = -1; ox <= 1; ox++) {
            float u = u0 + float(ox) * (du / 3.0);
            vec3 rgb = clamp(HOOKED_tex(vec2(u, v)).rgb, 0.0, 1.0);
            vec3 p = pow(rgb, vec3(1.0 / m2));
            vec3 lin = pow(max(p - c1, 0.0) / max(c2 - c3 * p, 1e-6), vec3(1.0 / m1)) * 10000.0;
            float Y = dot(lin, vec3(0.2627, 0.6780, 0.0593));

            float yn = pow(clamp(Y / 10000.0, 0.0, 1.0), m1);
            float y_pq = pow((c1 + c2 * yn) / (1.0 + c3 * yn), m2);
            sum_pq += y_pq;

            float bw = smoothstep(bright_thr * 0.5, bright_thr * 1.5, Y);
            sum_bw += bw;
            sum_bpq += y_pq * bw;

            float tw = smoothstep(top_pq_thr - 0.02, top_pq_thr + 0.02, y_pq);
            sum_tw += tw;
        }
    }

    return vec4(sum_pq, sum_bw, sum_tw, sum_bpq) / 9.0;
}

//!HOOK OUTPUT
//!BIND LUMA_GRID
//!SAVE SCENE_STATS
//!WIDTH 1
//!HEIGHT 1
//!COMPONENTS 4
//!DESC Reduce Grid into Frame PQ Average, Bright Area, Specular Area, and Sky Average

vec4 hook() {
    vec4 acc = vec4(0.0);
    for (int y = 0; y < 18; y++) {
        float v = (float(y) + 0.5) / 18.0;
        for (int x = 0; x < 32; x++) {
            float u = (float(x) + 0.5) / 32.0;
            acc += LUMA_GRID_tex(vec2(u, v));
        }
    }
    acc /= 576.0;

    float avg_pq = clamp(acc.r, 0.0, 1.0);
    float bright_area = clamp(acc.g, 0.0, 1.0);
    float top_area = clamp(acc.b, 0.0, 1.0);
    float bright_avg_pq = (bright_area > 0.002) ? clamp(acc.a / bright_area, 0.0, 1.0) : avg_pq;
    return vec4(avg_pq, bright_area, top_area, bright_avg_pq);
}

//!HOOK OUTPUT
//!BIND LUMA_GRID
//!SAVE PEAK_STATS
//!WIDTH 1
//!HEIGHT 1
//!COMPONENTS 4
//!DESC Panning-Safe Measured Pixel Peak Floor

vec4 hook() {
    float p1 = 0.0;
    float p2 = 0.0;
    float p3 = 0.0;
    for (int y = 0; y < 18; y++) {
        float v = (float(y) + 0.5) / 18.0;
        for (int x = 0; x < 32; x++) {
            float u = (float(x) + 0.5) / 32.0;
            float cell_pq = LUMA_GRID_tex(vec2(u, v)).r;
            if (cell_pq > p1) {
                p3 = p2;
                p2 = p1;
                p1 = cell_pq;
            } else if (cell_pq > p2) {
                p3 = p2;
                p2 = cell_pq;
            } else if (cell_pq > p3) {
                p3 = cell_pq;
            }
        }
    }
    float measured_peak_pq = 0.50 * p1 + 0.30 * p2 + 0.20 * p3;
    return vec4(measured_peak_pq, p1, 0.0, 1.0);
}

//!HOOK OUTPUT
//!BIND HOOKED
//!SAVE FIRE_GRID
//!WIDTH 16
//!HEIGHT 9
//!COMPONENTS 1
//!DESC Detect Bright Warm-Chroma Fire/Explosion Coverage

vec4 hook() {
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;

    float du = 0.90 / 16.0;
    float dv = 0.76 / 9.0;
    float u0 = 0.05 + HOOKED_pos.x * 0.90;
    float v0 = 0.12 + HOOKED_pos.y * 0.76;

    float sum_fire = 0.0;
    for (int oy = 0; oy < 2; oy++) {
        float v = v0 + (float(oy) - 0.5) * (dv * 0.5);
        for (int ox = 0; ox < 2; ox++) {
            float u = u0 + (float(ox) - 0.5) * (du * 0.5);
            vec3 rgb = clamp(HOOKED_tex(vec2(u, v)).rgb, 0.0, 1.0);
            vec3 p = pow(rgb, vec3(1.0 / m2));
            vec3 lin = pow(max(p - c1, 0.0) / max(c2 - c3 * p, 1e-6), vec3(1.0 / m1)) * 10000.0;
            float Y = dot(lin, vec3(0.2627, 0.6780, 0.0593));
            float max_c = max(lin.r, max(lin.g, lin.b));

            // Warm saturated high-luma fire/explosion mask (excludes sky, clouds, and skin tones)
            float hi_luma = smoothstep(80.0, 150.0, Y);
            float warm_rb = smoothstep(0.35, 0.62, (lin.r - lin.b) / max(max_c, 1.0));
            float warm_rg = smoothstep(0.0, 0.16, (lin.r - lin.g * 0.82) / max(lin.r, 1.0));
            sum_fire += hi_luma * warm_rb * warm_rg;
        }
    }
    return vec4(sum_fire * 0.25, 0.0, 0.0, 0.0);
}

//!HOOK OUTPUT
//!BIND FIRE_GRID
//!SAVE FIRE_STATS
//!WIDTH 1
//!HEIGHT 1
//!COMPONENTS 1
//!DESC Reduce Warm-Chroma Fire Coverage

vec4 hook() {
    float acc = 0.0;
    for (int y = 0; y < 9; y++) {
        float v = (float(y) + 0.5) / 9.0;
        for (int x = 0; x < 16; x++) {
            float u = (float(x) + 0.5) / 16.0;
            acc += FIRE_GRID_tex(vec2(u, v)).r;
        }
    }
    return vec4(clamp(acc / 144.0, 0.0, 1.0), 0.0, 0.0, 0.0);
}

//!HOOK OUTPUT
//!BIND HOOKED
//!BIND SCENE_STATS
//!BIND PEAK_STATS
//!BIND FIRE_STATS
//!DESC Scene-Aware PQ J-Curve Hermite ITM (1600 nit OLED)

const float DISPLAY_PEAK = 1600.0;
const float X_PEAK = 0.80310;     // nits_to_pq(1600.0)
const float SKY_CAP_PQ = 0.63830; // nits_to_pq(350.0)

const float PQ_M1 = 0.1593017578125;
const float PQ_M2 = 78.84375;
const float PQ_C1 = 0.8359375;
const float PQ_C2 = 18.8515625;
const float PQ_C3 = 18.6875;

float nits_to_pq(float nits) {
    float y = pow(clamp(nits / 10000.0, 0.0, 1.0), PQ_M1);
    return pow((PQ_C1 + PQ_C2 * y) / (1.0 + PQ_C3 * y), PQ_M2);
}

float pq_to_nits(float pq) {
    float p = pow(clamp(pq, 0.0, 1.0), 1.0 / PQ_M2);
    return pow(max(p - PQ_C1, 0.0) / max(PQ_C2 - PQ_C3 * p, 1e-6), 1.0 / PQ_M1) * 10000.0;
}

float eval_hermite(float t, float y0, float y1, float m0, float m1, float dx) {
    float t2 = t * t;
    float t3 = t2 * t;
    float h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
    float h10 = t3 - 2.0 * t2 + t;
    float h01 = -2.0 * t3 + 3.0 * t2;
    float h11 = t3 - t2;
    return h00 * y0 + h10 * (m0 * dx) + h01 * y1 + h11 * (m1 * dx);
}

int mod10(int v) {
    return v - (v / 10) * 10;
}

bool glyph_px(int ch, int cx, int cy) {
    if (ch < 0 || ch > 18 || cx < 0 || cx > 2 || cy < 0 || cy > 4) return false;
    const int GLYPHS[19] = int[19](
        31599, 11415, 29671, 29647, 23497, // 0 1 2 3 4
        31183, 31215, 29266, 31727, 31695, // 5 6 7 8 9
        2, 17492, 1040, 31716, 31087,      // . > : P G
        11245, 23533, 21157, 2728          // A H % X
    );
    int bit = (4 - cy) * 3 + (2 - cx);
    return ((GLYPHS[ch] >> bit) & 1) == 1;
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    bool is_active = (base_gain > 1.001 || hi_boost > 1.001);
    if (!is_active && show_hud < 0.5) return c;

    // 1. Scene statistics and peak inputs
    vec4 stats = SCENE_STATS_tex(vec2(0.5));
    float avg_pq = stats.r;
    float bright_area = stats.g;
    float top_area = stats.b;
    float bright_avg_pq = stats.a;

    float fire_area = clamp(FIRE_STATS_tex(vec2(0.5)).r, 0.0, 1.0);
    float fire_w = smoothstep(0.16, 0.34, fire_area);

    float measured_peak = pq_to_nits(PEAK_STATS_tex(vec2(0.5)).r);
    float s_in = clamp(max(scene_peak, measured_peak), 1.0, DISPLAY_PEAK);

    float d_lock = clamp(day_lock, 0.0, 1.0);
    float n_lock = clamp(night_lock, 0.0, 1.0);

    float x_src = nits_to_pq(s_in);
    float y_dst = x_src;
    float x_p = 0.22;
    float y_p = 0.22;
    bool hi_active = false;

    if (is_active) {
        // 2. Scene weights and temporal day/night locks
        float dark_w = (1.0 - smoothstep(0.15, 0.27, avg_pq)) * (1.0 - d_lock);

        float lift_apl_taper = 1.0 - smoothstep(0.48, 0.64, avg_pq);
        float day_mid_comp = smoothstep(0.30, 0.44, avg_pq);

        float high_apl_taper = 1.0 - smoothstep(0.38, 0.54, avg_pq);
        float area_w_spec = smoothstep(0.12, 0.34, bright_area);
        float area_taper = 1.0 - smoothstep(0.28, 0.78, bright_area);

        // Bright daylight sky detection (excluding warm flames/explosions)
        float sky_apl_w = smoothstep(0.32, 0.42, avg_pq);
        float sky_area_w = smoothstep(0.18, 0.38, bright_area);
        float bright_sky_w = max(sky_apl_w, sky_area_w * smoothstep(0.26, 0.36, avg_pq)) * (1.0 - fire_w);

        // Specular highlight / sun punch weight
        float small_peak_w = 1.0 - smoothstep(0.04, 0.18, top_area);
        float hdr_peak_w = smoothstep(0.67, 0.73, x_src);
        float spec_gap_w = smoothstep(0.03, 0.08, x_src - bright_avg_pq);
        float spec_punch_w = area_w_spec * small_peak_w * hdr_peak_w * spec_gap_w;

        // 3. Dynamic peak expansion
        float expand_base = clamp((hi_boost - 1.0) * 0.435, 0.0, 1.0);
        float low_nit_rescue = smoothstep(3.4, 4.5, hi_boost);
        float base_taper = mix(min(high_apl_taper, area_taper), 1.0, clamp(max(n_lock * 0.75, fire_w * 0.85), 0.0, 1.0));
        float base_frac = 0.85 + 0.15 * base_taper;
        float spec_frac = spec_punch_w * 1.00 * (0.65 + 0.35 * high_apl_taper);
        float expand_frac = expand_base * max(base_frac, spec_frac);

        float frame_night_w = 1.0 - smoothstep(0.22, 0.33, avg_pq);
        float night_w = clamp(max(frame_night_w * (1.0 - d_lock), n_lock), 0.0, 1.0);
        float emissive_w = smoothstep(0.43, 0.495, x_src);
        float balanced_w = night_w * emissive_w;

        float low_apl_spec = (1.0 - smoothstep(0.22, 0.27, avg_pq))
                           * (1.0 - smoothstep(0.05, 0.11, bright_area))
                           * smoothstep(0.585, 0.618, x_src);

        float night_gap = mix(0.121, 0.195, smoothstep(0.585, 0.618, x_src));
        night_gap = mix(night_gap, 0.305, low_nit_rescue);

        float high_src_w = smoothstep(0.54, 0.65, x_src);
        float high_src_base = mix(0.148, 0.100, smoothstep(0.625, 0.675, x_src));
        float high_src_gap = mix(high_src_base, 0.130, bright_sky_w);
        high_src_gap = mix(high_src_gap, 0.175, low_nit_rescue * (1.0 - bright_sky_w));
        float day_gap = mix(mix(0.165, 0.240, low_nit_rescue), high_src_gap, high_src_w);
        day_gap = max(day_gap, 0.175 * max(low_apl_spec, fire_w));

        float max_pq_gap = max(mix(day_gap, night_gap, balanced_w), 0.16 * spec_punch_w);
        float eff_gap = min(max(X_PEAK - x_src, 0.0), max_pq_gap);
        y_dst = x_src + eff_gap * expand_frac;
        hi_active = (y_dst > x_src + 0.002);

        // 4. Mid-tone pivot (x_p, y_p)
        x_p = clamp(max(avg_pq, 0.22), 0.25 * x_src, 0.72 * x_src);
        float base_str = clamp((base_gain - 1.0) / 1.5, 0.0, 1.35);
        float pq_lift = (mix(0.066, 0.078, day_mid_comp) * lift_apl_taper + 0.014 * dark_w) * base_str;
        y_p = clamp(x_p + pq_lift, x_p, x_p + max(y_dst - x_p, 0.0) * 0.68);

        // 5. C1-continuous J-shaped Hermite tangents
        float s1 = y_p / max(x_p, 1e-5);
        float s2 = (y_dst - y_p) / max(x_src - x_p, 1e-5);

        float lift_norm = clamp(pq_lift / 0.076, 0.0, 1.0);
        float m0_day = mix(1.0, 0.84, lift_norm);
        float m0 = clamp(mix(m0_day, 1.08, dark_w * clamp(base_str, 0.0, 1.0)), 0.82, min(1.16, 2.0 * s1));

        float mp_harm = (2.0 * s1 * s2) / max(s1 + s2, 1e-5);
        mp_harm = clamp(mp_harm, 0.5 * min(s1, s2), 2.0 * min(s1, s2));

        float j_dark = smoothstep(1.06, 1.50, s2) * (0.45 + 0.55 * dark_w);
        float j_peak = 0.35 * high_src_w * (1.0 - bright_sky_w) * smoothstep(1.02, 1.12, s2);
        float firework_w = smoothstep(0.59, 0.62, x_src) * dark_w;
        float j_skew = clamp(max(j_dark, j_peak), 0.0, 1.0) * (1.0 - 0.85 * firework_w);

        float mp_j = min(mp_harm, min(0.92, 0.70 * s2));
        float mp = mix(mp_harm, mp_j, j_skew);

        float m1_base = clamp(s2 * 1.15, 0.5 * s2, 2.0 * s2);
        float m1_s = mix(m1_base, 2.35 * s2, j_skew);

        float a_s = mp / max(s2, 1e-5);
        float b_s = m1_s / max(s2, 1e-5);
        float r2 = a_s * a_s + b_s * b_s;
        if (r2 > 8.5) {
            float k = sqrt(8.5 / r2);
            mp *= k;
            m1_s *= k;
        }

        // 5b. Three-segment sky-hold / specular-punch knee
        float span_w = smoothstep(0.10, 0.18, x_src - x_p);
        float spec_bend = spec_punch_w * expand_base * span_w;
        bool use_knee = (spec_bend > 0.001);
        float x_k = 0.0;
        float y_k = 0.0;
        float mp_k = 0.0;
        float mk = 0.0;
        float m1_k = 0.0;
        if (use_knee) {
            x_k = clamp(bright_avg_pq + 0.015, x_p + 0.04, x_src - 0.04);
            float y_k_lo = y_p + (y_dst - y_p) * 0.12;
            float y_k_hi = y_p + (y_dst - y_p) * 0.85;
            float y_k_raw = x_k + 0.015 * spec_punch_w;
            y_k = clamp(min(y_k_raw, SKY_CAP_PQ), y_k_lo, y_k_hi);

            float s2_k = (y_k - y_p) / max(x_k - x_p, 1e-5);
            float s3_k = (y_dst - y_k) / max(x_src - x_k, 1e-5);
            mp_k = (2.0 * s1 * s2_k) / max(s1 + s2_k, 1e-5);
            mp_k = clamp(mp_k, 0.5 * min(s1, s2_k), 2.0 * min(s1, s2_k));
            mk = (2.0 * s2_k * s3_k) / max(s2_k + s3_k, 1e-5);
            mk = clamp(mk, 0.5 * min(s2_k, s3_k), 2.0 * min(s2_k, s3_k));
            m1_k = clamp(s3_k * 1.15, 0.5 * s3_k, 2.0 * s3_k);
        }

        // 6. PQ decode -> spline mapping -> chroma soft-shoulder -> PQ encode
        vec3 rgb = clamp(c.rgb, 0.0, 1.0);
        vec3 p = pow(rgb, vec3(1.0 / PQ_M2));
        vec3 lin_nits = pow(max(p - PQ_C1, 0.0) / max(PQ_C2 - PQ_C3 * p, 1e-6), vec3(1.0 / PQ_M1)) * 10000.0;

        float Y = dot(lin_nits, vec3(0.2627, 0.6780, 0.0593));
        float max_c = max(lin_nits.r, max(lin_nits.g, lin_nits.b));
        if (Y > 1e-6 && max_c > 1e-6) {
            float x = nits_to_pq(Y);
            float y_pq;
            if (x <= x_p) {
                float t = x / max(x_p, 1e-5);
                y_pq = eval_hermite(t, 0.0, y_p, m0, mp, x_p);
            } else if (x <= x_src) {
                float t = (x - x_p) / max(x_src - x_p, 1e-5);
                y_pq = eval_hermite(t, y_p, y_dst, mp, m1_s, x_src - x_p);
            } else {
                y_pq = y_dst + (x - x_src) * 0.85;
            }

            if (use_knee) {
                float y_pq_3;
                if (x <= x_p) {
                    float t = x / max(x_p, 1e-5);
                    y_pq_3 = eval_hermite(t, 0.0, y_p, m0, mp_k, x_p);
                } else if (x <= x_k) {
                    float t = (x - x_p) / max(x_k - x_p, 1e-5);
                    y_pq_3 = eval_hermite(t, y_p, y_k, mp_k, mk, x_k - x_p);
                } else if (x <= x_src) {
                    float t = (x - x_k) / max(x_src - x_k, 1e-5);
                    y_pq_3 = eval_hermite(t, y_k, y_dst, mk, m1_k, x_src - x_k);
                } else {
                    y_pq_3 = y_dst + (x - x_src) * 0.85;
                }
                y_pq = mix(y_pq, y_pq_3, spec_bend);
            }

            float Y_out = min(pq_to_nits(min(y_pq, X_PEAK)), DISPLAY_PEAK);

            vec3 lin_scaled = lin_nits * (Y_out / Y);
            float peak_c = max(lin_scaled.r, max(lin_scaled.g, lin_scaled.b));
            if (peak_c > DISPLAY_PEAK * 0.85) {
                float sat = clamp((peak_c - Y_out) / max(peak_c, 1e-6), 0.0, 1.0);
                float sat_w = smoothstep(0.25, 0.55, sat);
                float knee = mix(DISPLAY_PEAK, DISPLAY_PEAK * 0.85, sat_w);
                if (peak_c > knee) {
                    float head = DISPLAY_PEAK - knee;
                    float excess = peak_c - knee;
                    float peak_out = (head > 1e-3) ? (knee + head * (excess / (excess + head))) : DISPLAY_PEAK;
                    lin_scaled *= (peak_out / peak_c);
                }
            }
            vec3 lin_out = clamp(lin_scaled / 10000.0, 0.0, DISPLAY_PEAK / 10000.0);
            vec3 y = pow(lin_out, vec3(PQ_M1));
            vec3 pq_out = pow((PQ_C1 + PQ_C2 * y) / (1.0 + PQ_C3 * y), vec3(PQ_M2));
            c.rgb = mix(vec3(0.0), pq_out, greaterThan(rgb, vec3(0.0)));
        }
    }

    // 7. Optional real-time GPU HUD
    if (show_hud > 0.5) {
        float sc = max(2.0, floor(HOOKED_size.y / 360.0));
        vec2 origin = vec2(6.0, 18.0) * sc;
        vec2 cell = floor((HOOKED_pos * HOOKED_size - origin) / sc);
        int gx = int(cell.x);
        int gy = int(cell.y);

        if (gx >= 0 && gx < 79 && gy >= 0 && gy < 21) {
            c.rgb *= 0.22;

            float avg_nits = pq_to_nits(avg_pq);
            float pivot_gain = 1.0;
            if (is_active) {
                float xp_nits = max(pq_to_nits(x_p), 0.1);
                float yp_nits = pq_to_nits(y_p);
                pivot_gain = clamp(yp_nits / xp_nits, 1.0, 9.99);
            }
            float target_peak = pq_to_nits(y_dst);

            int p_in  = min(9999, int(floor(s_in + 0.5)));
            int p_out = min(9999, int(floor(target_peak + 0.5)));
            int g_int = int(floor(pivot_gain * 100.0 + 0.5));
            int a_int = min(999, int(floor(avg_nits + 0.5)));
            int h_int = min(99, int(floor(bright_area * 100.0 + 0.5)));

            int ch = -1;
            int cx = -1;
            int cy = -1;

            if (gy >= 2 && gy < 7 && gx >= 2 && gx < 77) {
                cy = gy - 2;
                int idx = (gx - 2) / 4;
                cx = (gx - 2) - idx * 4;
                if (idx == 0) ch = 13;
                else if (idx == 1) ch = 12;
                else if (idx == 2) ch = (p_in >= 1000) ? mod10(p_in / 1000) : -1;
                else if (idx == 3) ch = (p_in >= 100)  ? mod10(p_in / 100)  : -1;
                else if (idx == 4) ch = (p_in >= 10)   ? mod10(p_in / 10)   : -1;
                else if (idx == 5) ch = mod10(p_in);
                else if (idx == 6) ch = 11;
                else if (idx == 7) ch = (p_out >= 1000) ? mod10(p_out / 1000) : -1;
                else if (idx == 8) ch = (p_out >= 100)  ? mod10(p_out / 100)  : -1;
                else if (idx == 9) ch = (p_out >= 10)   ? mod10(p_out / 10)   : -1;
                else if (idx == 10) ch = mod10(p_out);
                else if (idx == 12) ch = 14;
                else if (idx == 13) ch = 12;
                else if (idx == 14) ch = mod10(g_int / 100);
                else if (idx == 15) ch = 10;
                else if (idx == 16) ch = mod10(g_int / 10);
                else if (idx == 17) ch = mod10(g_int);
                else if (idx == 18) ch = 18;
            } else if (gy >= 9 && gy < 14 && gx >= 2 && gx < 46) {
                cy = gy - 9;
                int idx = (gx - 2) / 4;
                cx = (gx - 2) - idx * 4;
                if (idx == 0) ch = 15;
                else if (idx == 1) ch = 12;
                else if (idx == 2) ch = (a_int >= 100) ? mod10(a_int / 100) : -1;
                else if (idx == 3) ch = (a_int >= 10)  ? mod10(a_int / 10)  : -1;
                else if (idx == 4) ch = mod10(a_int);
                else if (idx == 6) ch = 16;
                else if (idx == 7) ch = 12;
                else if (idx == 8) ch = (h_int >= 10) ? mod10(h_int / 10) : -1;
                else if (idx == 9) ch = mod10(h_int);
                else if (idx == 10) ch = 17;
            }

            if (ch >= 0 && glyph_px(ch, cx, cy)) {
                c.rgb = vec3(0.56);
            }

            if (gy >= 16 && gy < 19 && gx >= 2 && gx < 77) {
                float bf = float(gx - 2) / 75.0;
                float in_pos = s_in / DISPLAY_PEAK;
                float out_pos = target_peak / DISPLAY_PEAK;

                vec3 bar_col = vec3(0.22);
                if (bf <= out_pos) {
                    if (hi_active) bar_col = vec3(0.58, 0.48, 0.20);
                    else           bar_col = vec3(0.25, 0.56, 0.42);
                }
                if (abs(bf - in_pos) < (1.0 / 75.0)) {
                    bar_col = vec3(0.60);
                }
                c.rgb = bar_col;
            }
        }
    }

    return c;
}
