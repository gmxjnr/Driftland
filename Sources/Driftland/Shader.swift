// Metal source, compiled at runtime so the Swift package needs no Metal build step.
//
// Uniform layout for sceneFrag (array of float4):
//   u[0]  = drawable px width, px height, px per point, time
//   u[1]  = growth (0..1), daylight (0..1), rect count, style
//   u[2]  = clouds on, particles on, life on, particle kind
//   u[3]  = draw fake icons, unused, field width (pt), field height (pt)
//   u[4..11]  = palette (deep, shallow, foam/glow, shore, land, land detail, particle, life)
//   u[12..]   = icon rects (x, y, w, h in points, top-left origin) – only for previews
//
// fieldFrag writes the signed distance to the (smooth) union of icon rects into a
// low-res texture, so the per-frame pass never loops over every icon.

let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; };

vertex VOut vmain(uint vid [[vertex_id]]) {
    float2 uv = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(uv * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

#define COL(i) (pal[(i)].rgb)

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}
static float2 hash22(float2 p) {
    float n = hash21(p);
    return float2(n, hash21(p + n * 19.19));
}
static float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hash21(i), b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}
static float fbm(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * vnoise(p);
        p = p * 2.03 + float2(17.1, 9.2);
        a *= 0.5;
    }
    return v;
}
static float sdBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
static float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// ---------- distance field pass ----------
// u[0] = cell size, rect count; u[1..n] = (centre x, centre y, half w, half h);
// then presence values (0 = gone, 1 = full island) packed four per float4.
fragment float4 fieldFrag(VOut in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float cell = u[0].x;
    int n = int(u[0].y);
    float2 p = in.pos.xy * cell;
    float d = 4000.0;
    for (int i = 0; i < n; i++) {
        float4 r = u[1 + i];
        float a = u[1 + n + i / 4][i % 4];
        float2 hs = max(r.zw * mix(0.35, 1.0, saturate(a)), float2(1.0));
        float rr = min(16.0, min(hs.x, hs.y));
        float di = sdBox(p - r.xy, hs, rr) + (1.0 - a) * 95.0;
        d = smin(d, di, 48.0);
    }
    return float4(clamp(d, -4000.0, 4000.0), 0, 0, 1);
}

// Signed "land" value: < 0 is land, > 0 is water, in points.
// Global growth sprouts unevenly across the screen rather than as one uniform shrink.
static float landE(float2 p, texture2d<float> F, sampler s, float2 fsize, float growth) {
    float d = F.sample(s, p / fsize).r;
    float warp = (fbm(p * 0.011 + 3.7) - 0.5) * 36.0 + (vnoise(p * 0.06) - 0.5) * 7.0;
    float g = saturate(growth * 1.6 - fbm(p * 0.003 + 5.0) * 0.6);
    return d - 14.0 + warp + (1.0 - g) * 240.0;
}

static float3 boats(float2 p, float t, float3 col, constant float4 *pal, float2 size) {
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float2 h = float2(hash21(float2(fi, 3.1)), hash21(float2(fi, 7.7)));
        float ang = h.x * 6.2831;
        float2 dir = float2(cos(ang), sin(ang));
        float2 span = size + 300.0;
        float2 raw = h * span + dir * t * (9.0 + h.y * 8.0);
        float2 pos = raw - span * floor(raw / span) - 150.0;
        float2 d = p - pos;
        float2 q = float2(dot(d, dir), dot(d, float2(-dir.y, dir.x)));
        if (q.x < 0.0 && q.x > -110.0) {
            float fade = 1.0 + q.x / 110.0;
            float v = abs(abs(q.y) - (-q.x) * 0.3);
            col = mix(col, COL(2), smoothstep(1.8, 0.0, v) * fade * 0.55);
            col = mix(col, COL(2), smoothstep(3.0, 0.0, abs(q.y)) * fade * 0.35);
        }
        float shadow = length((q - float2(-1.5, 1.5)) / float2(7.5, 3.0));
        col = mix(col, COL(0) * 0.5, smoothstep(1.3, 0.9, shadow) * 0.35);
        float hull = length(q / float2(7.0, 2.8));
        col = mix(col, COL(7), smoothstep(1.05, 0.85, hull));
    }
    return col;
}

// Styles 0/1 (water islands) and 2 (lava islands)
static float3 islandStyle(float2 p, float e, float t, int style, constant float4 *pal, float lifeOn, float2 size) {
    float3 col;
    if (e > 0.0) {
        if (style == 2) {
            float flow = fbm(p * 0.006 + float2(t * 0.02, -t * 0.015));
            float flow2 = fbm(p * 0.018 - float2(t * 0.03, t * 0.01) + flow * 2.5);
            float heat = smoothstep(0.35, 0.8, flow2);
            col = mix(COL(0), COL(1), heat * 0.9);
            col += COL(2) * smoothstep(45.0, 0.0, e) * 0.55;
            col = mix(col, COL(2), smoothstep(3.0, 0.0, e) * 0.9);
        } else {
            float depth = smoothstep(0.0, 120.0, e + (fbm(p * 0.01) - 0.5) * 50.0);
            col = mix(COL(1), COL(0), depth);
            float r1 = vnoise(p * 0.05 + float2(t * 0.35, t * 0.15));
            float r2 = vnoise(p * 0.043 - float2(t * 0.2, -t * 0.3));
            float caustic = pow(saturate(1.0 - abs(r1 - r2) * 2.0), 10.0);
            col += COL(2) * caustic * 0.14 * (1.0 - depth * 0.7);
            float wave = 0.5 + 0.5 * sin(e * 0.32 - t * 1.5);
            float foam = smoothstep(5.0, 0.0, e) + smoothstep(18.0, 2.0, e) * smoothstep(0.8, 1.0, wave) * 0.7;
            col = mix(col, COL(2), saturate(foam) * 0.9);
            if (lifeOn > 0.01 && e > 22.0) col = mix(col, boats(p, t, col, pal, size), lifeOn);
        }
    } else {
        float inl = -e;
        float n1 = fbm(p * 0.045);
        float3 land = COL(4) * (0.88 + 0.24 * n1);
        float patchv = smoothstep(0.52, 0.6, fbm(p * 0.022 + 11.0));
        float trees = smoothstep(0.55, 0.75, vnoise(p * 0.35)) * patchv;
        land = mix(land, COL(5), patchv * 0.7);
        land = mix(land, COL(5) * 0.75, trees * 0.6);
        if (style == 2) {
            float c = abs(vnoise(p * 0.05) - vnoise(p * 0.05 + 7.3));
            land = mix(land, COL(2) * 0.8, smoothstep(0.03, 0.0, c) * 0.5 * smoothstep(6.0, 20.0, inl));
        }
        float beach = smoothstep(9.0, 3.0, inl + (vnoise(p * 0.1) - 0.5) * 4.0);
        col = mix(land, COL(3), beach);
        col *= 0.92 + 0.08 * smoothstep(0.0, 30.0, inl);
    }
    return col;
}

// Style 3: puffy clouds over a patchwork meadow
static float3 cloudStyle(float2 p, float e, float t, constant float4 *pal,
                         texture2d<float> F, sampler s, float2 fsize, float growth) {
    float2 cellp = floor(p / 90.0 + (fbm(p * 0.003) - 0.5) * 2.0);
    float fields = hash21(cellp);
    float3 ground = mix(COL(0), COL(1), fields * 0.55 + fbm(p * 0.004) * 0.45);
    ground *= 0.9 + 0.2 * fbm(p * 0.03);
    float rows = 0.5 + 0.5 * sin((p.x + p.y * (fields - 0.5)) * 0.25);
    ground *= 0.96 + 0.04 * rows;
    float es = landE(p - float2(22.0, 30.0), F, s, fsize, growth);
    ground *= 1.0 - 0.32 * smoothstep(10.0, -25.0, es);
    float puffE = e - (fbm(p * 0.04 + float2(t * 0.03, 0.0)) - 0.5) * 18.0;
    if (puffE > 0.0) {
        return mix(ground, COL(3), smoothstep(2.0, 0.0, puffE));
    }
    float inl = -puffE;
    float puff = fbm(p * 0.03 + float2(t * 0.02, 0.0));
    float3 cloud = mix(COL(3), COL(4), smoothstep(0.0, 28.0, inl) * (0.6 + 0.4 * puff));
    cloud = mix(cloud, COL(2), smoothstep(0.55, 0.8, puff) * 0.5);
    return cloud;
}

// Style 4: topographic contour lines
static float3 contourStyle(float2 p, float e, float t, constant float4 *pal) {
    float f = e + (fbm(p * 0.0025 + float2(t * 0.006, 0.0)) - 0.5) * 300.0 * smoothstep(0.0, 200.0, e);
    float band = f / 20.0 - t * 0.12;
    float fr = fract(band);
    float w = fwidth(band);
    float line = 1.0 - smoothstep(0.0, w * 1.5, min(fr, 1.0 - fr));
    float3 col = mix(COL(0), COL(1), smoothstep(0.0, 1.0, fbm(p * 0.002)) * 0.8);
    col = mix(col, COL(2), line * 0.55);
    if (e < 0.0) {
        col = mix(col, COL(4), 0.85 * smoothstep(0.0, 6.0, -e));
    }
    col = mix(col, COL(2), smoothstep(2.0, 0.0, abs(e)) * 0.8);
    return col;
}

// Style 5: flowing silk gradient
static float3 silkStyle(float2 p, float e, float t, constant float4 *pal, float2 size) {
    float2 q = p / size.y;
    float flow = fbm(q * 1.6 + float2(t * 0.02, t * 0.01));
    float v = sin(q.x * 3.0 + q.y * 2.0 + flow * 5.0 + t * 0.1);
    float3 col = mix(COL(0), COL(1), smoothstep(-1.0, 1.0, v));
    col += COL(2) * pow(saturate(1.0 - abs(v)), 6.0) * 0.35;
    if (e > 0.0) {
        col += COL(2) * smoothstep(90.0, 0.0, e) * 0.22;
    } else {
        col = mix(col, COL(4), 0.75 * smoothstep(0.0, 8.0, -e));
    }
    col = mix(col, COL(2), smoothstep(2.0, 0.0, abs(e)) * 0.5);
    return col;
}

// kind: 1 snow, 2 embers, 3 fireflies, 4 petals
static float particles(float2 p, float t, int kind) {
    float acc = 0.0;
    for (int L = 0; L < 3; L++) {
        float fl = float(L);
        float cell = 70.0 + fl * 35.0;
        float2 vel = float2(0.0);
        if (kind == 1) vel = float2(6.0, 20.0 + fl * 9.0);
        else if (kind == 2) vel = float2(5.0, -(16.0 + fl * 7.0));
        else if (kind == 4) vel = float2(14.0, 14.0 + fl * 6.0);
        float2 q = p + float2(fl * 31.7, fl * 17.3) - vel * t;
        q.x += sin(t * 0.7 + q.y * 0.02 + fl) * 6.0;
        float2 g = floor(q / cell);
        float2 f = q - g * cell;
        float2 h = hash22(g + fl * 7.0);
        if (hash21(g * 1.7 + fl) > 0.55) continue;
        float2 c = (0.25 + 0.5 * h) * cell;
        if (kind == 3) c += float2(sin(t * 0.7 + h.y * 6.28), cos(t * 0.5 + h.x * 6.28)) * cell * 0.2;
        float r = (kind == 3) ? 1.8 : (1.1 + fl * 0.5);
        if (kind == 4) r += 0.6;
        float dd = length(f - c);
        float a = smoothstep(r + 1.0, r - 0.5, dd);
        if (kind == 2 || kind == 3) a += 0.35 * smoothstep(r * 5.0, 0.0, dd);
        if (kind == 3) a *= 0.5 + 0.5 * sin(t * 2.0 + h.x * 20.0);
        acc += a * (1.0 - fl * 0.2);
    }
    return saturate(acc);
}

static float3 drawIcons(float2 p, float3 col, constant float4 *u, int n) {
    for (int i = 0; i < n; i++) {
        float4 r = u[39 + i];
        float2 c = r.xy + float2(r.z * 0.5, r.w * 0.36);
        float s = r.z * 0.22;
        float di = sdBox(p - c, float2(s, s * 0.8), 4.0);
        col = mix(col, float3(0.36, 0.64, 0.98), smoothstep(2.0, 0.0, di));
        float dl = sdBox(p - (r.xy + float2(r.z * 0.5, r.w * 0.8)), float2(r.z * 0.26, 3.5), 3.5);
        col = mix(col, float3(0.96), smoothstep(2.0, 0.0, dl) * 0.8);
    }
    return col;
}

// Style 6: a city at night seen from above; icons sit on quiet plazas.
static float3 cityStyle(float2 p, float e, float t, constant float4 *pal) {
    const float B = 66.0, street = 9.0;
    float2 g = floor(p / B);
    float2 f = p - g * B;
    float3 col;
    if (f.x < street || f.y < street) {
        col = COL(0);
        // car lights along the streets
        bool horiz = f.y < street;
        float lane = horiz ? g.y : g.x;
        float along = horiz ? p.x : p.y;
        float across = horiz ? f.y : f.x;
        float dir = hash21(float2(lane, 4.0)) > 0.5 ? 1.0 : -1.0;
        float spd = 30.0 + hash21(float2(lane, 9.0)) * 40.0;
        float cell = 140.0;
        float q = along + dir * t * spd + hash21(float2(lane, 2.0)) * cell;
        float k = q - cell * floor(q / cell);
        float ck = floor(q / cell);
        if (hash21(float2(ck, lane)) > 0.45) {
            float side = dir > 0.0 ? street * 0.3 : street * 0.7;
            float dl = length(float2(k - cell * 0.5, (across - side) * 2.2));
            float3 light = dir > 0.0 ? COL(6) : COL(7);
            col += light * smoothstep(3.5, 0.0, dl) * 1.2 + light * smoothstep(14.0, 0.0, dl) * 0.12;
        }
    } else {
        float hb = hash21(g);
        col = COL(1) * (0.65 + 0.45 * hb);
        float2 w = (f - street) / 5.0;
        float2 wc = floor(w);
        float2 wf = fract(w);
        float lit = step(0.62 - hb * 0.15, hash21(wc + g * 17.0));
        float blink = 0.75 + 0.25 * sin(t * (0.5 + hash21(wc + g) * 2.0) + hb * 30.0);
        float win = step(0.25, wf.x) * step(wf.x, 0.75) * step(0.25, wf.y) * step(wf.y, 0.75);
        col += COL(6) * win * lit * blink * 0.55;
        float edge = min(min(f.x - street, f.y - street), min(B - f.x, B - f.y));
        col *= 0.8 + 0.2 * smoothstep(0.0, 4.0, edge);
    }
    if (e > 0.0) {
        col += COL(2) * smoothstep(30.0, 0.0, e) * 0.18;
    } else {
        float3 plaza = COL(4) * (0.9 + 0.1 * vnoise(p * 0.08));
        float tiles = step(0.94, fract(p.x / 24.0)) + step(0.94, fract(p.y / 24.0));
        plaza += COL(2) * saturate(tiles) * 0.05;
        col = mix(col, plaza, smoothstep(0.0, 4.0, -e));
    }
    col = mix(col, COL(2), smoothstep(2.5, 0.0, abs(e)) * 0.7);
    return col;
}

// Style 7: rolling sand dunes; icons sit in palm oases ringed with water.
static float3 duneStyle(float2 p, float e, float t, constant float4 *pal) {
    float n = fbm(p * 0.0025);
    float ridge = sin(p.x * 0.018 + p.y * 0.011 + n * 14.0 + fbm(p * 0.008) * 4.0);
    float shadeSide = smoothstep(-0.2, 1.0, ridge);
    float3 col = mix(COL(0), COL(1), shadeSide);
    col *= 0.93 + 0.07 * vnoise(p * 0.6 + float2(t * 2.0, t * 0.5));
    if (e > 0.0) {
        float water = smoothstep(14.0, 10.0, e);
        float damp = smoothstep(32.0, 12.0, e);
        col = mix(col, COL(3), damp * 0.6);
        float shimmer = 0.85 + 0.15 * sin(e * 0.8 - t * 1.4 + vnoise(p * 0.05) * 4.0);
        col = mix(col, COL(2) * shimmer, water);
    } else {
        float inl = -e;
        float3 grass = COL(4) * (0.85 + 0.3 * fbm(p * 0.05));
        float palms = smoothstep(0.62, 0.78, vnoise(p * 0.12)) * smoothstep(6.0, 18.0, inl);
        grass = mix(grass, COL(5), palms);
        float fronds = smoothstep(0.55, 0.75, vnoise(p * 0.45 + float2(sin(t * 0.6) * 0.3, 0.0))) * palms;
        grass = mix(grass, COL(5) * 0.7, fronds * 0.5);
        col = mix(COL(2), grass, smoothstep(0.0, 4.0, inl));
    }
    return col;
}

// Style 8: a hexagon grid that lights up around the islands, with pulses rolling outwards.
static float3 hexStyle(float2 p, float e, float t, constant float4 *pal) {
    float2 q = p / 28.0;
    const float2 r = float2(1.0, 1.7320508);
    float2 h = r * 0.5;
    float2 a = q - r * floor(q / r) - h;
    float2 b = (q - h) - r * floor((q - h) / r) - h;
    float2 gv = dot(a, a) < dot(b, b) ? a : b;
    float2 id = q - gv;
    float2 ag = abs(gv);
    float hd = max(dot(ag, normalize(r)), ag.x);
    float edge = 0.5 - hd;
    float line = smoothstep(0.06, 0.0, edge);
    float near = smoothstep(220.0, 0.0, e);
    float pulse = smoothstep(0.85, 1.0, sin(e * 0.035 - t * 1.4)) * smoothstep(500.0, 50.0, e);
    float flick = 0.6 + 0.4 * hash21(id + floor(t * 0.5));
    float3 col = COL(0) + COL(1) * (0.25 + 0.75 * near * flick) * 0.35;
    col += COL(2) * line * (0.08 + near * 0.6 + pulse * 0.6);
    if (e < 0.0) {
        col = mix(col, COL(4) + COL(2) * line * 0.25, smoothstep(0.0, 5.0, -e));
    }
    col += COL(2) * smoothstep(3.0, 0.0, abs(e)) * 0.5;
    return col;
}

// Style 9: deep space; icons sit on lit asteroid plateaus.
static float3 spaceStyle(float2 p, float e, float t, constant float4 *pal, float2 size) {
    float3 col = COL(0);
    float neb = fbm(p * 0.0018 + float2(t * 0.004, 0.0));
    float neb2 = fbm(p * 0.004 - float2(0.0, t * 0.006) + neb);
    col += COL(1) * smoothstep(0.35, 0.8, neb) * 0.95;
    col += COL(2) * smoothstep(0.5, 0.85, neb2) * 0.4;
    for (int L = 0; L < 3; L++) {
        float fl = float(L);
        float cell = 26.0 + fl * 22.0;
        float2 sp = p + float2(t * (1.0 + fl * 1.5), 0.0);
        float2 g = floor(sp / cell);
        float2 f = sp - g * cell;
        float2 hh = hash22(g + fl * 13.0);
        float star = smoothstep(1.4 + fl * 0.5, 0.0, length(f - hh * cell));
        float tw = 0.6 + 0.4 * sin(t * (1.0 + hh.x * 3.0) + hh.y * 40.0);
        col += COL(6) * star * tw * step(0.35, hash21(g + 3.3 + fl)) * (1.2 - fl * 0.25);
    }
    if (e > 0.0) {
        col += COL(2) * smoothstep(24.0, 0.0, e) * 0.35;
    } else {
        float inl = -e;
        float3 rock = mix(COL(5), COL(4), fbm(p * 0.03));
        float crater = smoothstep(0.08, 0.0, abs(vnoise(p * 0.04) - 0.5)) * 0.25;
        rock *= 1.0 - crater;
        float rim = smoothstep(10.0, 0.0, inl);
        rock = mix(rock, COL(2), rim * 0.55);
        col = rock;
    }
    return col;
}

// ---------- wildlife & traffic ----------

static float sdSeg(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    return length(pa - ba * h);
}

// A gull seen from above, flying along +x; flap in -1..1.
static float birdShape(float2 q, float flap) {
    float spread = 6.5 + 3.0 * (0.5 + 0.5 * flap);
    float sweep = -3.5 - 1.5 * flap;
    float d = min(sdSeg(q, float2(0.5, 0.0), float2(sweep, spread)),
                  sdSeg(q, float2(0.5, 0.0), float2(sweep, -spread)));
    d = min(d, length(q / float2(3.2, 1.1)) - 0.4);
    return d - 0.8;
}

static float3 birds(float2 p, float t, float3 col, float3 bc, float2 size, float life) {
    for (int f = 0; f < 2; f++) {
        float2 h = hash22(float2(float(f), 33.0));
        float ang = h.x * 6.2831;
        float2 dir = float2(cos(ang), sin(ang));
        float2 span = size + 1800.0;
        float2 raw = h * span + dir * t * (38.0 + h.y * 14.0);
        float2 fc = raw - span * floor(raw / span) - 900.0;
        const float2 sh = float2(26.0, 36.0);
        if (length(p - fc) > 110.0 && length(p - fc - sh) > 110.0) continue;
        float2 side = float2(-dir.y, dir.x);
        for (int k = 0; k < 5; k++) {
            float kk = float(k) - 2.0;
            float fk = float(k);
            float2 bp = fc - dir * abs(kk) * 15.0 + side * kk * 17.0
                      + float2(sin(t * 1.3 + fk), cos(t * 1.1 + fk * 2.0)) * 2.5;
            float flap = sin(t * 9.0 + fk * 1.3);
            float2 ds = p - bp - sh;
            float dsh = birdShape(float2(dot(ds, dir), dot(ds, side)) * 0.78, flap) / 0.78;
            col *= 1.0 - 0.25 * smoothstep(3.0, -0.5, dsh) * life;
            float2 d = p - bp;
            float db = birdShape(float2(dot(d, dir), dot(d, side)) * 0.78, flap) / 0.78;
            col = mix(col, bc, smoothstep(1.0, 0.0, db) * life);
        }
    }
    return col;
}

static float3 sealife(float2 p, float e, float t, float3 col, constant float4 *pal, float2 size, float life) {
    // Small schools circling in the shallows and open water.
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float2 h = hash22(float2(fi, 21.0));
        float2 c = (0.25 + 0.5 * h) * size;
        float rad = 45.0 + 35.0 * h.x;
        if (length(p - c) > rad + 30.0) continue;
        float sgn = (i % 2 == 0) ? 1.0 : -1.0;
        for (int k = 0; k < 5; k++) {
            float fk = float(k);
            float a = sgn * t * (0.35 + 0.15 * h.y) + fk * 0.42 + h.x * 6.28;
            float2 fp = c + (rad + sin(fk * 2.1) * 8.0) * float2(cos(a), sin(a));
            float2 d = p - fp;
            if (dot(d, d) > 400.0) continue;
            float2 dir = sgn * float2(-sin(a), cos(a));
            float2 q = float2(dot(d, dir), dot(d, float2(-dir.y, dir.x)));
            float body = (length(q / float2(4.5, 1.6)) - 1.0) * 1.6;
            float tail = sdSeg(q, float2(-4.0, 0.0), float2(-7.5, 2.0 * sin(t * 10.0 + fk))) - 0.7;
            float fa = smoothstep(0.8, -0.6, min(body, tail)) * smoothstep(16.0, 30.0, e) * life;
            col = mix(col, COL(0) * 0.5, fa * 0.6);
        }
    }
    // A whale that drifts through deep water, diving and surfacing.
    float2 span = size + 700.0;
    float2 dirW = normalize(float2(1.0, 0.3));
    float2 raw = float2(0.3, 0.6) * span + dirW * t * 9.0;
    float2 wp = raw - span * floor(raw / span) - 350.0;
    float2 d = p - wp;
    if (dot(d, d) < 170.0 * 170.0) {
        float2 side = float2(-dirW.y, dirW.x);
        float2 q = float2(dot(d, dirW), dot(d, side));
        float swim = sin(t * 0.8) * 4.0;
        float body = smoothstep(1.05, 0.75, length((q - float2(0.0, swim * 0.2)) / float2(50.0, 13.0)));
        float fl = min(sdSeg(q, float2(-46.0, swim * 0.6), float2(-64.0, 13.0 + swim)),
                       sdSeg(q, float2(-46.0, swim * 0.6), float2(-64.0, -13.0 + swim)));
        float fluke = smoothstep(5.0, 2.0, fl);
        float dive = smoothstep(-0.3, 0.6, sin(t * 0.06 + 1.0));
        float depthOK = smoothstep(50.0, 110.0, e);
        col = mix(col, COL(0) * 0.42, max(body, fluke) * dive * depthOK * 0.65 * life);
        // spout when it surfaces
        float blow = smoothstep(0.93, 1.0, sin(t * 0.45)) * dive * depthOK;
        float2 head = wp + dirW * 42.0;
        float spray = fbm(p * 0.25 + float2(0.0, t * 3.0));
        col = mix(col, COL(2), smoothstep(14.0, 2.0, length(p - head)) * blow * spray * 1.2 * life);
    }
    return col;
}

static float3 planes(float2 p, float t, float3 col, float2 size, float life) {
    for (int i = 0; i < 2; i++) {
        float2 h = hash22(float2(float(i), 71.0));
        float ang = h.x * 6.2831;
        float2 dir = float2(cos(ang), sin(ang));
        float2 span = size + 2400.0;
        float2 raw = h * span + dir * t * 70.0;
        float2 pp = raw - span * floor(raw / span) - 1200.0;
        float2 d = p - pp;
        if (dot(d, d) > 70.0 * 70.0) continue;
        float2 side = float2(-dir.y, dir.x);
        float2 q = float2(dot(d, dir), dot(d, side));
        float body = min(min(sdSeg(q, float2(-9.0, 0.0), float2(9.0, 0.0)) - 1.3,
                             sdSeg(q, float2(1.5, -10.0), float2(1.5, 10.0)) - 1.0),
                         sdSeg(q, float2(-8.0, -4.0), float2(-8.0, 4.0)) - 0.7);
        col = mix(col, float3(0.55, 0.58, 0.66), smoothstep(1.0, 0.0, body) * 0.75 * life);
        float blink = step(0.5, fract(t * 0.9 + h.y));
        float lr = length(q - float2(1.5, -10.5)), lg = length(q - float2(1.5, 10.5));
        col += float3(1.0, 0.2, 0.2) * (smoothstep(1.6, 0.0, lr) + smoothstep(9.0, 0.0, lr) * 0.25) * blink * life;
        col += float3(0.2, 1.0, 0.4) * (smoothstep(1.6, 0.0, lg) + smoothstep(9.0, 0.0, lg) * 0.25) * blink * life;
        float strobe = step(fract(t * 0.7 + h.x), 0.06);
        col += float3(1.0) * smoothstep(14.0, 0.0, length(q + float2(9.0, 0.0))) * strobe * 0.8 * life;
    }
    return col;
}

static float3 meteors(float2 p, float t, float3 col, constant float4 *pal, float2 size, float life) {
    for (int i = 0; i < 2; i++) {
        float period = 6.0 + float(i) * 3.7;
        float k = floor(t / period);
        float ph = fract(t / period);
        if (ph > 0.16) continue;
        float2 h = hash22(float2(k, 5.0 + float(i)));
        float ang = 0.35 + h.x * 0.9;
        float2 dir = float2(cos(ang), sin(ang));
        float2 head = h * size * float2(0.8, 0.5) + dir * (ph / 0.16) * 520.0;
        float2 d = p - head;
        float along = dot(d, -dir);
        float perp = abs(dot(d, float2(-dir.y, dir.x)));
        if (along < -3.0 || along > 170.0) continue;
        float fade = sin(ph / 0.16 * 3.1416);
        float streak = smoothstep(1.6, 0.0, perp) * (1.0 - saturate(along / 170.0)) * fade;
        col += COL(6) * streak * life + COL(2) * smoothstep(6.0, 0.0, length(d)) * fade * 0.5 * life;
    }
    // a slow satellite
    float2 sp = float2(fract(t * 0.004 + 0.3), fract(t * 0.0025 + 0.7)) * size;
    float blinkS = 0.6 + 0.4 * step(0.5, fract(t * 0.5));
    col += COL(6) * smoothstep(1.6, 0.0, length(p - sp)) * blinkS * life;
    return col;
}

static float3 wildlife(float2 p, float e, float t, int style, constant float4 *pal, float2 size,
                       float life, float3 col) {
    if (style <= 1 && e > 0.0) col = sealife(p, e, t, col, pal, size, life);
    if (style <= 1 || style == 3 || style == 7) {
        float3 bc = (style == 3 || style == 7) ? float3(0.16, 0.17, 0.2) : float3(0.97);
        col = birds(p, t, col, bc, size, life);
    }
    if (style == 6) col = planes(p, t, col, size, life);
    if (style == 9 && e > 0.0) col = meteors(p, t, col, pal, size, life * smoothstep(0.0, 10.0, e));
    return col;
}

// Expanding rings where the cursor moved or the desktop was clicked.
// rip: (x, y, age seconds, strength)
static float3 ripples(float2 p, float e, float3 col, constant float4 *u, int count, float3 glow) {
    float bright = 0.0, dark = 0.0;
    for (int i = 0; i < count; i++) {
        float4 r = u[23 + i];
        float d = length(p - r.xy);
        float radius = r.z * (70.0 + 50.0 * r.w);
        if (d > radius + 40.0) continue;
        float w = 4.0 + r.z * 5.0;
        float fade = (1.0 - smoothstep(0.0, 1.0, r.z / 2.2)) * r.w;
        float x = (d - radius) / w;
        bright += exp(-x * x) * fade;
        float x2 = (d - radius * 0.55) / w;
        bright += exp(-x2 * x2) * fade * 0.45;
        float x3 = (d - radius + w * 1.7) / w;
        dark += exp(-x3 * x3) * fade * 0.6;
    }
    float mask = smoothstep(3.0, 14.0, e);
    col *= 1.0 - saturate(dark) * 0.22 * mask;
    col += glow * saturate(bright) * 0.32 * mask;
    return col;
}

// ---------- your wallpaper: glass islands ----------
// COL(2) rim light, COL(3) shadow, COL(4) glass tint,
// COL(5) = (tint amount, dim outside islands, blur level / 10)
static float3 glassStyle(float2 p, float e, float t, constant float4 *pal, float2 size,
                         texture2d<float> W, float wAspect) {
    constexpr sampler ms(address::clamp_to_edge, filter::linear, mip_filter::linear);
    float sa = size.x / size.y;
    float2 uv = p / size;
    if (wAspect > sa) uv.x = 0.5 + (uv.x - 0.5) * sa / wAspect;
    else              uv.y = 0.5 + (uv.y - 0.5) * wAspect / sa;

    float3 k = COL(5);
    float3 bg = W.sample(ms, uv, level(0.0)).rgb;
    bg *= 1.0 - k.y * smoothstep(-2.0, 10.0, e);

    // Soft drop shadow just outside the glass.
    float sh = smoothstep(34.0, 0.0, e) * smoothstep(-4.0, 2.0, e);
    bg = mix(bg, COL(3), sh * 0.22);
    if (e > 1.5) return bg;

    // Frosted body: blurred wallpaper (mip chain + a few taps), lightly magnified towards the rim.
    float lv = k.z * 10.0;
    float2 px = 1.0 / float2(W.get_width(), W.get_height()) * exp2(lv) * 0.7;
    float2 bend = uv + (uv - 0.5) * 0.0 + float2(0.0, smoothstep(-26.0, 0.0, e) * 0.004);
    float3 blur = W.sample(ms, bend, level(lv)).rgb * 0.4
                + (W.sample(ms, bend + float2(px.x, 0.0), level(lv)).rgb
                 + W.sample(ms, bend - float2(px.x, 0.0), level(lv)).rgb
                 + W.sample(ms, bend + float2(0.0, px.y), level(lv)).rgb
                 + W.sample(ms, bend - float2(0.0, px.y), level(lv)).rgb) * 0.15;
    float3 glass = mix(blur, COL(4), k.x);
    // fine frost grain + a slow sheen sweeping across
    glass += (vnoise(p * 0.9) - 0.5) * 0.025;
    float sweep = smoothstep(0.0, 0.5, sin(dot(p, float2(0.006, 0.004)) - t * 0.25)) * 0.05;
    glass += sweep;

    // Rim: bright inner edge, a little brighter on the upper-left.
    float rim = smoothstep(-7.0, 0.0, e) * smoothstep(1.5, -0.5, e);
    float lightDir = 0.6 + 0.4 * saturate(1.0 - (p.x / size.x + p.y / size.y));
    glass += COL(2) * rim * 0.35 * lightDir;

    float m = smoothstep(1.0, -1.0, e);
    return mix(bg, glass, m);
}

// Everything one scene contributes: landscape, cloud shadows, particles.
static float3 shade(float2 p, float e, float t, constant float4 *pal, float4 meta, float2 size,
                    float clouds, float parts, float life, float day,
                    texture2d<float> F, sampler s, float2 fsize, float growth,
                    texture2d<float> W, float wAspect) {
    int style = int(meta.x);
    int pkind = int(meta.y);
    float3 col;
    if (style == 3)      col = cloudStyle(p, e, t, pal, F, s, fsize, growth);
    else if (style == 4) col = contourStyle(p, e, t, pal);
    else if (style == 5) col = silkStyle(p, e, t, pal, size);
    else if (style == 6) col = cityStyle(p, e, t, pal);
    else if (style == 7) col = duneStyle(p, e, t, pal);
    else if (style == 8) col = hexStyle(p, e, t, pal);
    else if (style == 9) col = spaceStyle(p, e, t, pal, size);
    else if (style == 10) { col = glassStyle(p, e, t, pal, size, W, wAspect); day = 1.0; }
    else                 col = islandStyle(p, e, t, style, pal, life, size);

    if (life > 0.01) col = wildlife(p, e, t, style, pal, size, life, col);

    if (clouds > 0.01 && (style <= 3 || style == 7)) {
        float cs = smoothstep(0.52, 0.72, fbm(p * 0.0022 + float2(t * 0.010, t * 0.004)));
        col *= 1.0 - 0.2 * cs * clouds;
    }
    // City and space are night scenes already; everything else dims for the night.
    if (style != 6 && style != 9) col = mix(col * float3(0.30, 0.36, 0.58), col, day);
    if (parts > 0.01 && pkind > 0) {
        float a = particles(p, t, pkind) * parts;
        if (pkind == 3) a *= 1.0 - day * 0.8;
        col = mix(col, pal[6].rgb, a);
    }
    return col;
}

// u[0]  = px width, px height, px per point, time
// u[1]  = growth, daylight, icon count, unused
// u[2]  = clouds, particles, life (0..1 fades), transition progress (1 = done)
// u[3]  = draw icons, wallpaper aspect, field width, field height (points)
// u[4..11]  current palette, u[12] = current style, particle
// u[13..20] previous palette, u[21] = previous style, particle
// u[22]     ripple count; u[23..38] ripples (x, y, age, strength)
// u[39..]   icon rects for previews
fragment float4 sceneFrag(VOut in [[stage_in]],
                          constant float4 *u [[buffer(0)]],
                          texture2d<float> F [[texture(0)]],
                          texture2d<float> W [[texture(1)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float scale = u[0].z;
    float t = u[0].w;
    float2 p = in.pos.xy / scale;
    float2 size = u[0].xy / scale;
    float growth = u[1].x;
    float day = u[1].y;
    int n = int(u[1].z);
    float clouds = u[2].x, parts = u[2].y, life = u[2].z, prog = u[2].w;
    float2 fsize = u[3].zw;

    float e = landE(p, F, s, fsize, growth);
    float wa = u[3].y;
    float3 col = shade(p, e, t, u + 4, u[12], size, clouds, parts, life, day, F, s, fsize, growth, W, wa);

    if (prog < 1.0) {
        // Organic reveal: the new scene spreads out from the centre along a noisy front.
        float3 old = shade(p, e, t, u + 13, u[21], size, clouds, parts, life, day, F, s, fsize, growth, W, wa);
        float2 q = (p - size * 0.5) / size.y;
        float thr = length(q) * 0.75 + fbm(p * 0.004 + 2.0) * 0.45;
        float k = prog * 1.25;
        float m = smoothstep(thr - 0.06, thr + 0.02, k);
        col = mix(old, col, m);
        float edge = smoothstep(0.05, 0.0, abs(k - thr - 0.01));
        col += u[6].rgb * edge * 0.25 * (1.0 - prog);
    }

    int rc = int(u[22].x);
    if (rc > 0) col = ripples(p, e, col, u, rc, u[6].rgb);

    if (u[3].x > 0.5) col = drawIcons(p, col, u, n);

    float2 v = p / size - 0.5;
    col *= 1.0 - 0.22 * dot(v, v);
    return float4(col, 1.0);
}
"""#
