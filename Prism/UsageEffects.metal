#include <metal_stdlib>
using namespace metal;

// Smooth value noise. All coordinates are in local points, independent of
// the card's scroll position and the screen's pixel density.
static float hash21(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static float noise(float2 p) {
    float2 cell = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(cell), hash21(cell + float2(1, 0)), f.x),
               mix(hash21(cell + float2(0, 1)), hash21(cell + 1.0), f.x), f.y);
}

// Layered aurora ribbons and an orbiting point of light on the capsule rim.
// The centre stays dim enough for the native text drawn above this shader.
[[ stitchable ]] half4 wispAurora(float2 position, float4 bounds, float time, half4 tint) {
    float2 uv = (position - bounds.xy) / bounds.zw;
    float2 p = (uv - 0.5) * float2(bounds.z / bounds.w, 1.0);
    float halfLine = max(0.0, (bounds.z / bounds.w - 1.0) * 0.5);
    float edge = 0.5 - length(float2(max(abs(p.x) - halfLine, 0.0), p.y));
    float3 base = float3(tint.rgb);
    float t = time * 0.78 + 4.0 * base.b + 7.0 * base.g;
    float3 deep = base * base * base;
    float a = sin(3.6 * p.x + t + 0.8 * sin(5.0 * p.y - t));
    float b = sin(5.4 * p.x - t * 1.45 + a);
    float ribbon = abs(p.y - 0.23 * a - 0.17 * b);
    float veil = exp2(-7.0 * ribbon) + 0.36 * exp2(-36.0 * ribbon);
    float3 rgb = float3(0.055, 0.050, 0.095) + deep * (0.24 + 0.13 * b + 0.19 * veil);
    rgb += base * (0.13 * veil + 0.43 * exp2(-10.0 * max(edge, 0.0)));
    float2 orbit = float2((halfLine + 0.45) * cos(t), 0.48 * sin(t));
    float glow = exp2(-4.6 * length(p - orbit));
    float rim = 1.0 - smoothstep(0.012, 0.048, edge);
    rgb = mix(rgb, mix(base, float3(1), 0.27 + 0.25 * a), rim * 0.84);
    rgb += glow * (base + float3(0.48)) * (1.0 - smoothstep(0.05, 0.24, edge));
    rgb *= 1.0 - 0.31 * smoothstep(0.08, 0.30, edge);
    return half4(half3(saturate(rgb)), 1);
}

// Turbulence rises from the lower edge. The fill is clipped at the exact
// remaining fraction, so the sparks never imply extra available quota.
[[ stitchable ]] half4 wispFlame(float2 position, float4 bounds, float time,
                               half4 tint, float remaining, float heat) {
    float2 xy = position - bounds.xy;
    float2 uv = xy / bounds.zw;
    float2 p = xy / bounds.w;
    float3 hue = float3(tint.rgb);
    float t = time * (0.80 + 0.50 * heat) + 5.0 * hue.b;
    float3 track = float3(0.212, 0.203, 0.248) * (0.85 + 0.15 * uv.y);
    if (remaining <= 0.0) {
        float ash = noise(float2(p.x * 1.6, p.y + 0.23 * t));
        float fleck = smoothstep(0.64, 0.97, ash) * exp2(-8.0 * abs(uv.y - 0.68));
        return half4(half3(track * 0.82 + float3(0.94, 0.22, 0.04) * fleck), 1);
    }
    float width = bounds.z * remaining;
    float radius = min(bounds.w, width) * 0.5;
    float end = width - xy.x;
    if (end < -0.5) return half4(half3(track), 1);
    float tip = radius - length(float2(max(0.0, radius - end), xy.y - bounds.w * 0.5));
    float coverage = smoothstep(-0.35, 0.35, tip);
    if (heat == 0.0) {
        // A steady current at normal levels. Reserve the fast flames for warnings.
        float wave = 0.47 + 0.23 * sin(p.x * 0.49 - t * 1.8) + 0.16 * sin(p.x * 0.84 + t);
        float light = exp2(-6.5 * abs(uv.y - wave));
        float3 rgb = mix(hue * hue * 0.63, hue, 0.52 + 0.34 * sin(p.x * 0.36 - t * 2.4 + 2.2 * uv.y));
        rgb += (0.28 + 0.24 * hue) * light + 0.26 * exp2(-8.0 * abs(uv.y - 0.85));
        rgb += 0.42 * exp2(-0.18 * abs(end - radius));
        return half4(half3(mix(track, saturate(rgb), coverage)), 1);
    }
    float2 flow = float2(p.x * 0.83 - t, p.y * 1.55 + t * 1.45);
    float curl = noise(flow * 0.68);
    float flame = 0.58 * curl + 0.29 * noise(flow * 2.1 + curl * 1.5) + 0.13 * noise(flow * 4.3);
    float fire = saturate(uv.y * 0.72 + (flame - 0.45) * 1.6 + 0.16);
    float core = smoothstep(0.55, 1.04, fire);
    float3 hot = mix(hue, float3(1, 0.80, 0.28), heat);
    float3 rgb = mix(0.43 * hue * hue, hue, smoothstep(0.0, 0.68, fire));
    rgb = mix(rgb, mix(hot, float3(1), 0.68), core);
    rgb += 0.25 * hue * exp2(-11.0 * uv.y);
    rgb += 0.44 * exp2(-0.22 * abs(end)) * (0.8 + 0.2 * sin(4.0 * t));
    return half4(half3(mix(track, saturate(rgb), coverage)), 1);
}

// The moving waves meet underneath the native thumb. Coordinates are based
// on the full track, so dragging never stretches the pattern or resets time.
[[ stitchable ]] half4 wispEffort(float2 position, float4 bounds, float time,
                                float effort, float rightToLeft) {
    float2 uv = (position - bounds.xy) / bounds.zw;
    float span = bounds.z / bounds.w;
    float x = mix(uv.x, 1.0 - uv.x, rightToLeft) * span;
    float y = uv.y - 0.5;
    float d = 0.5 + (span - 1.0) * effort - x;
    float t = time * 1.25;
    float2 q = float2(max(0.5 - min(x, span - x), 0.0), y);
    float edge = 0.5 - length(q);
    float3 blue = float3(0.21, 0.62, 1.0);
    float3 violet = float3(0.53, 0.33, 1.0);
    float3 pink = float3(1.0, 0.34, 0.78);
    float3 hue = mix(blue, violet, smoothstep(0.0, 0.6, effort));
    float3 accent = mix(float3(0.36, 0.95, 1.0), pink, smoothstep(0.35, 1.0, effort));
    float3 track = float3(0.16, 0.155, 0.21) + hue * 0.18 * exp2(-2.4 * abs(d));
    float rim = exp2(-40.0 * max(edge, 0.0));
    track += 0.09 * rim;
    if (d < -0.5) return half4(half3(track), 1);

    float spread = (0.10 + effort * 0.18) * smoothstep(0.0, 1.5, d);
    float a = sin(x * 2.35 - t + sin(1.8 * x + t) * 0.48);
    float b = sin(x * 3.25 - 1.7 * t + a);
    float c = sin(x * 4.1 - 2.6 * t + b);
    float wave = abs(y - spread * (a + 0.26 * b));
    float echo = abs(y + spread * (0.86 * b + 0.18 * c));
    float3 rgb = 0.09 + hue * (0.32 + 0.2 * (0.5 + y));
    rgb += hue * (0.57 * exp2(-8.0 * wave) + 0.34 * exp2(-65.0 * wave));
    rgb += accent * (0.48 * exp2(-9.0 * echo) + 0.31 * exp2(-78.0 * echo));
    rgb += (0.14 + 0.23 * effort) * exp2(-53.0 * wave);
    rgb += hue * (0.33 * rim + 0.52 * exp2(-2.7 * abs(d)));

    // A faster second current and drifting points of light at higher levels.
    if (effort > 0.4) {
        float2 grid = float2(x * 2.2 - time * 2.6, uv.y * 6.0);
        float2 cell = floor(grid);
        float2 star = fract(grid) - 0.25 - 0.5 * float2(hash21(cell), hash21(cell + 1.0));
        star.x *= 1.7;
        float light = exp2(-140.0 * dot(star, star)) * smoothstep(0.40, 0.95, hash21(cell + 3.0));
        rgb += smoothstep(0.4, 1.0, effort) * (light + 0.28 * accent * exp2(-46.0 * abs(y - c * spread)));
    }
    float boundary = length(float2(min(d, 0.0), y));
    return half4(half3(mix(track, saturate(rgb), 1.0 - smoothstep(0.475, 0.5, boundary))), 1);
}

// Refracted light on a dark glass sphere. Rotate the environment under a
// fixed highlight to keep the silhouette stable even at small text sizes.
[[ stitchable ]] half4 wispThinking(float2 position, float4 bounds, float time) {
    float2 p = (position - bounds.xy - bounds.zw * 0.5) * 2.0 / min(bounds.z, bounds.w);
    float r = length(p);
    float z = sqrt(saturate(1.0 - dot(p, p)));
    float t = time * 0.94;
    float2 axis = float2(cos(t), sin(t));
    float2 uv = float2(dot(p, axis), dot(p, float2(-axis.y, axis.x)));
    float bend = uv.x * uv.y * 1.7 + z * 1.2;
    float twist = 3.4 * bend - t * 1.7;
    float film = uv.y * 3.7 + sin(twist) * 0.78 + 1.2 * sin(uv.x * 3.4 - t);
    float light = 0.5 + 0.5 * cos(film);
    float3 cyan = float3(0.25, 0.93, 1.0);
    float3 lilac = float3(0.75, 0.45, 1.0);
    float3 hue = mix(cyan, lilac, smoothstep(-0.55, 0.48, uv.x + 0.3 * sin(twist)));
    float3 rgb = float3(0.065, 0.045, 0.20) + hue * (0.22 + 0.76 * light * light);
    rgb += float3(0.48, 0.26, 0.46) * pow(light, 12.0);
    rgb += hue * (0.62 * pow(1.0 - z, 2.0) + 0.33 * exp2(-36.0 * abs(r - 0.85)));
    float2 glint = (p - float2(-0.32, -0.47)) * float2(0.74, 1.2);
    rgb += float3(0.92, 0.96, 1.0) * exp2(-34.0 * dot(glint, glint));
    float alpha = 1.0 - smoothstep(0.91, 1.0, r);
    return half4(half3(saturate(rgb) * alpha), half(alpha));
}

// The history comes from the same PCM slices sent for transcription.
// Silence is a flat line. Time only changes colour, never the signal height.
[[ stitchable ]] half4 wispVoice(float2 position, float4 bounds, float time,
                                 device const float *levels, int count) {
    if (count <= 0) return half4(0);
    float2 uv = (position - bounds.xy) / bounds.zw;
    float sample = uv.x * float(count - 1);
    int i = clamp(int(sample), 0, count - 1);
    float amp = saturate(mix(levels[i], levels[min(i + 1, count - 1)], smoothstep(0.0, 1.0, fract(sample))));
    float y = abs(uv.y - 0.5) * bounds.w;
    float h = 0.85 + amp * (0.49 * bounds.w - 0.85);
    float stroke = 1.0 - smoothstep(h - 0.7, h + 0.7, y);
    float edge = exp2(-0.88 * abs(y - h));
    float blend = 0.5 + 0.5 * sin(7.0 * uv.x - 2.2 * time);
    float3 tint = mix(float3(0.48, 0.83, 1.0), float3(0.78, 0.52, 1.0), blend);
    float3 rgb = mix(tint * (0.74 + 0.26 * amp), float3(1.0), 0.60 * edge);
    float alpha = saturate((stroke + edge * amp * 0.52) * (0.54 + 0.46 * uv.x));
    return half4(half3(rgb * alpha), half(alpha));
}
