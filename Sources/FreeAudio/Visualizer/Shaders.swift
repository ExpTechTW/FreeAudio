/// The visualizer's shaders, compiled when its window first opens: the package is also built where Metal's own
/// compiler isn't installed.
enum Shaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

/// Matches `VisualizerRenderer.Uniforms`.
struct Uniforms {
    float2 size;      // points
    float scale;      // pixels per point
    float time;
    float pulse;      // the bass hitting, 0...1
    float energy;     // the bars' average height
    float head;       // the history's newest row, 0...1
    float gain;       // makes the wave fill its space
    float4 insets;    // top, left, bottom, right of the scales
    float4 colors[4];
};

struct Pixel { float4 position [[position]]; };

vertex Pixel cover(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    return { float4(corner * 2 - 1, 0, 1) };
}

constant int barCount = 64;
constant int rowCount = 256;
constant int waveCount = 1024;
constant sampler smooth(filter::linear, address::repeat, address::clamp_to_edge);
constant sampler rows(filter::linear, s_address::clamp_to_edge, t_address::repeat);

static float3 palette(constant Uniforms &u, float t) {
    t = saturate(t) * 3;
    int i = min(int(t), 2);
    return mix(u.colors[i].rgb, u.colors[i + 1].rgb, smoothstep(0.0, 1.0, t - i));
}

/// Hides the steps between dark shades that 8 bits can't tell apart.
static float4 finish(float3 color, float2 pixel) {
    float noise = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
    return float4(color + (noise - 0.5) / 255, 1);
}

static float3 backdrop(constant Uniforms &u, float2 p) {
    float2 uv = p / u.size;
    float3 base = u.colors[0].rgb * 0.035 + 0.012;
    float glow = exp(-length((uv - float2(0.5, 0.9)) * float2(1.5, 1.9)) * 2.6);
    return base + u.colors[1].rgb * glow * (0.05 + 0.16 * u.energy + 0.05 * u.pulse);
}

static float roundedBox(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

// MARK: Bars

/// The bars and their caps above `ground`, as light with its strength in `a`.
static float4 barLight(constant Uniforms &u, constant float2 *bars, float2 p, float margin, float ground, float space) {
    float pitch = (u.size.x - 2 * margin) / barCount, x = (p.x - margin) / pitch;
    int here = int(floor(x));
    float halfWidth = pitch * 0.34, radius = min(halfWidth, 5.0);
    float4 light = 0;
    for (int bar = max(here - 1, 0); bar <= min(here + 1, barCount - 1); bar++) {
        float across = p.x - margin - (bar + 0.5) * pitch;
        float height = max(bars[bar].x * space, 2 * radius);
        float d = roundedBox(float2(across, p.y - (ground - height / 2)), float2(halfWidth, height / 2), radius);
        float up = saturate((ground - p.y) / space);
        float3 color = palette(u, 0.15 + 0.55 * float(bar) / barCount + 0.45 * up);
        float solid = saturate(0.5 - d * u.scale) * (0.62 + 0.38 * up / max(bars[bar].x, 0.05));
        float glow = exp(-max(d, 0.0) / 7) * bars[bar].x * 0.22;
        float cap = ground - max(bars[bar].y * space, 2 * radius) - 5;
        float capLight = saturate(0.5 - roundedBox(float2(across, p.y - cap), float2(halfWidth, 1.25), 1.25) * u.scale) * smoothstep(0.02, 0.06, bars[bar].y);
        light.rgb += color * max(solid, glow) + mix(color, float3(1), 0.45) * capLight * 0.9;
        light.a = max(light.a, max(solid, capLight));
    }
    return light;
}

fragment float4 bars(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float2 *bars [[buffer(1)]]) {
    float2 p = in.position.xy / u.scale;
    float margin = clamp(u.size.x * 0.07, 16.0, 120.0), ground = u.size.y * 0.74, space = ground - max(u.size.y * 0.1, 30.0);
    float3 color = backdrop(u, p);
    if (p.y <= ground) {
        color += barLight(u, bars, p, margin, ground, space).rgb;
    } else {
        // Their reflection fades into the floor.
        float depth = (p.y - ground) / (u.size.y - ground);
        color += barLight(u, bars, float2(p.x, 2 * ground - p.y - 2), margin, ground, space).rgb * 0.26 * pow(1 - depth, 2.2);
    }
    return finish(color, in.position.xy);
}

// MARK: Ring

fragment float4 ring(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float2 *bars [[buffer(1)]], constant float2 *wave [[buffer(2)]]) {
    float2 p = in.position.xy / u.scale, c = p - u.size / 2;
    float reach = min(u.size.x, u.size.y) / 2, inner = reach * (0.42 + 0.035 * u.pulse), space = reach * 0.5;
    float r = length(c), turn = u.time * 0.07;
    float angle = atan2(c.x, c.y) + turn;
    // Both halves show the same, from the bass at one end to the treble at the other.
    float side = abs(fract(angle / (2 * M_PI_F) + 0.5) - 0.5) * 2;
    // Hardly any music reaches the lowest bars, which would leave a gap.
    const int first = 5, count = barCount - first;
    float x = side * count;
    int bar = first + min(int(x), count - 1);
    float height = max(bars[bar].x, 0.012), arc = M_PI_F / count * r;
    float d = roundedBox(float2((fract(x) - 0.5) * arc, r - inner - height * space / 2), float2(arc * 0.3, height * space / 2), min(arc * 0.3, 3.0));
    float out = saturate((r - inner) / space);
    float3 color = backdrop(u, float2(u.size.x / 2, u.size.y * 0.9)) * exp(-r / reach) * 1.4 + u.colors[0].rgb * 0.03;
    color += palette(u, 0.1 + 0.4 * side + 0.6 * out) * max(saturate(0.5 - d * u.scale), exp(-max(d, 0.0) / 6) * height * 0.3);
    float cap = inner + max(bars[bar].y, 0.02) * space + 5;
    color += mix(palette(u, 0.9), float3(1), 0.4) * saturate(0.5 - roundedBox(float2((fract(x) - 0.5) * arc, r - cap), float2(arc * 0.3, 1.1), 1.1) * u.scale) * smoothstep(0.03, 0.08, bars[bar].y);
    // The wave runs around the inside.
    float along = side * (waveCount - 1) * 0.5;
    int i = int(along);
    float level = mix(wave[i].x + wave[i].y, wave[i + 1].x + wave[i + 1].y, along - i) / 2 * u.gain;
    float seam = smoothstep(0.0, 0.05, side) * smoothstep(1.0, 0.95, side);
    float line = abs(r - (inner * 0.86 + level * seam * inner * 0.1));
    color += palette(u, 0.75) * (saturate(1.4 - line * 1.2) * 0.75 + exp(-line / 9) * (0.08 + 0.25 * u.energy));
    color += palette(u, 0.35) * smoothstep(inner * 0.85, 0.0, r) * (0.05 + 0.22 * u.pulse + 0.12 * u.energy);
    return finish(color, in.position.xy);
}

// MARK: Ridges

struct Ridge {
    float4 position [[position]];
    float below;      // points under the line
    float depth;      // 0 in front, 1 at the back
    float height;
};

constant int ridgeCount = 60;

/// Each instance is one line of the landscape, from the back to the front, with the dark ground under it.
vertex Ridge ridgeLine(uint id [[vertex_id]], uint line [[instance_id]], constant Uniforms &u [[buffer(0)]], texture2d<float> history [[texture(0)]]) {
    float depth = float(ridgeCount - 1 - int(line)) / (ridgeCount - 1), z = 1 + depth * 2.1;
    float across = float(id / 2) / (rowCount - 1);
    float loud = history.sample(rows, float2((across * (rowCount - 1) + 0.5) / rowCount, u.head - depth * 0.42), level(0)).g;
    // Flat at both edges, so the lines run out into the dark.
    float shape = smoothstep(0.0, 0.16, across) * smoothstep(1.0, 0.84, across);
    float height = pow(loud, 1.5) * shape;
    float horizon = u.size.y * 0.3, front = u.size.y * 0.9;
    float x = u.size.x * (0.5 + (across - 0.5) * 1.5 / z), base = horizon + (front - horizon) * (1 / z - 1 / 3.1) / (1 - 1 / 3.1);
    float top = base - height * u.size.y * 0.42 / z;
    bool upper = id % 2 == 0;
    float y = upper ? top - 3 : max(base + u.size.y * 0.09, top + 3);
    return { float4(x / u.size.x * 2 - 1, 1 - y / u.size.y * 2, 0, 1), y - top, depth, height };
}

fragment float4 ridges(Ridge in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 p = in.position.xy / u.scale;
    float steep = max(length(float2(dfdx(in.below), dfdy(in.below))) * u.scale, 0.001);
    float d = abs(in.below) / steep, width = mix(1.5, 0.7, in.depth);
    float light = saturate((width / 2 - d) * u.scale + 0.5);
    float3 line = palette(u, 0.25 + in.height * 0.95) * mix(1.0, 0.18, pow(in.depth, 0.8)) * mix(0.3, 1.0, smoothstep(0.0, 0.06, in.height));
    float3 ground = backdrop(u, p) + palette(u, 0.3) * in.height * 0.16 * (1 - in.depth) * exp(-max(in.below, 0.0) / 40);
    // Above the line there's nothing of this ridge to see.
    if (in.below < 0 && light <= 0) discard_fragment();
    return finish(mix(ground, line, light), in.position.xy);
}

fragment float4 empty(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    return finish(backdrop(u, in.position.xy / u.scale), in.position.xy);
}

// MARK: Aurora

/// The light of three curtains at `uv`, each hanging over its own part of the spectrum and bright where that sounds.
static float3 curtains(constant Uniforms &u, constant float2 *bars, float2 uv) {
    float t = u.time * 0.8;
    float3 light = 0;
    for (int layer = 0; layer < 3; layer++) {
        float n = layer, x = uv.x * 1.7 + n * 1.37;
        float bend = sin(x * 1.6 + t * (0.19 + 0.04 * n) + n * 2.1);
        float edge = 0.70 - 0.13 * n + 0.085 * bend + 0.03 * sin(x * 4.3 - t * 0.31 + n * 4) + 0.008 * sin(x * 17 + t * 0.9);
        // Where the cloth turns away from the viewer more of it is seen at once, and it's brighter.
        float along = clamp(uv.x + 0.06 * bend, 0.0, 1.0);
        float place = (n + 0.15 + 0.8 * along) / 3 * (barCount - 6) + 5;
        int bar = min(int(place), barCount - 2);
        float level = mix(bars[bar].x, bars[bar + 1].x, smoothstep(0.0, 1.0, place - bar));
        float fold = x * 13 + 2.6 * sin(x * 2.3 + t * 0.35 + n) + 1.3 * sin(x * 5.9 - t * 0.23);
        float rays = 0.5 + 0.3 * sin(fold) + 0.2 * sin(fold * 3.3 + t * 0.8) + 0.12 * sin(fold * 7.1 - t * 1.3);
        float over = edge - uv.y;
        float tall = 0.10 + 0.34 * level;
        float hang = over > 0 ? smoothstep(0.0, 0.012, over) * exp(-over / tall) : 0;
        float hem = exp(-abs(over - 0.012) / 0.012);
        float strength = 0.10 + 1.25 * level * level + (layer == 0 ? 0.25 * u.pulse : 0);
        float3 low = palette(u, 0.95 - 0.12 * n), high = palette(u, 0.12 + 0.12 * n);
        light += (mix(low, high, saturate(over / tall * 0.75)) * hang * max(rays, 0.05) + low * hem * 0.22 * (0.4 + rays)) * strength;
    }
    return light;
}

fragment float4 aurora(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float2 *bars [[buffer(1)]]) {
    float2 p = in.position.xy / u.scale, uv = p / u.size;
    const float horizon = 0.8;
    float3 sky = u.colors[0].rgb;
    if (uv.y < horizon) {
        float3 color = mix(sky * 0.05, sky * 0.16 + u.colors[1].rgb * 0.05 * u.energy, smoothstep(0.1, horizon, uv.y)) + 0.006;
        // Stars, hidden by the light.
        float2 cell = floor(p / 23), spot = fract(sin(float2(dot(cell, float2(127.1, 311.7)), dot(cell, float2(269.5, 183.3)))) * 43758.5453);
        float star = saturate(1.1 - length(p - (cell + 0.15 + 0.7 * spot) * 23)) * step(0.82, spot.x) * spot.y;
        float3 light = curtains(u, bars, uv);
        color += star * 0.7 * exp(-dot(light, float3(3))) + light;
        return finish(color, in.position.xy);
    }
    // A lake under it: what's above, stretched and rippling.
    float depth = (uv.y - horizon) / (1 - horizon);
    float ripple = sin(uv.y * 260 / (0.35 + depth) + u.time * 1.6 + 3 * sin(uv.x * 9 + u.time * 0.5)) * 0.004 * (0.4 + depth);
    float2 above = float2(uv.x + ripple, horizon - depth * 0.62 + ripple);
    float3 color = sky * mix(0.12, 0.03, sqrt(depth)) + 0.005 + curtains(u, bars, above) * mix(0.5, 0.12, depth);
    return finish(color, in.position.xy);
}

// MARK: Wave

static float2 waveAt(constant float2 *wave, float2 gain, int i) { return wave[clamp(i, 0, waveCount - 1)] * gain; }

fragment float4 wave(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float2 *wave [[buffer(2)]]) {
    float2 p = in.position.xy / u.scale;
    float3 color = backdrop(u, float2(p.x, u.size.y * 0.9)) * 0.6;
    float pitch = u.size.x / (waveCount - 1), reach = u.size.y * 0.2;
    int here = int(p.x / pitch);
    for (int channel = 0; channel < 2; channel++) {
        float middle = u.size.y * (channel == 0 ? 0.3 : 0.7);
        float gain = -u.gain * reach;
        // As far as the nearest of the pieces around it.
        float d = 1e9;
        for (int i = here - 3; i <= here + 3; i++) {
            float2 a = float2(i * pitch, middle + waveAt(wave, gain, i)[channel]), b = float2((i + 1) * pitch, middle + waveAt(wave, gain, i + 1)[channel]);
            float2 along = b - a, from = p - a;
            d = min(d, length(from - along * saturate(dot(from, along) / dot(along, along))));
        }
        // The glow reaches further, and needs it less exactly.
        float far = d;
        for (int i = here - 32; i <= here + 32; i += 4) far = min(far, length(p - float2(i * pitch, middle + waveAt(wave, gain, i)[channel])));
        float3 tint = palette(u, channel == 0 ? 0.62 : 0.3);
        color += tint * exp(-far / 12) * 0.24 + mix(tint, float3(1), 0.35) * saturate((1.0 - d) * u.scale + 0.5) + tint * 0.3 * exp(-d / 2.2);
        color += tint * 0.12 * saturate(0.5 - (abs(p.y - middle) - 0.25) * u.scale);
    }
    return finish(color, in.position.xy);
}

// MARK: Spectrogram

fragment float4 spectrogram(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], texture2d<float> history [[texture(0)]]) {
    float2 p = in.position.xy / u.scale;
    float2 from = float2(u.insets.y, u.insets.x), space = u.size - from - u.insets.wz;
    float2 at = (p - from) / space;
    float3 color = u.colors[0].rgb * 0.02 + 0.012;
    if (all(at >= 0) && all(at <= 1)) {
        // Now is at the right; a pixel's width of the past for every few frames.
        float past = (1 - at.x) * min(space.x / 1100, 0.96);
        float level = history.sample(rows, float2(1 - at.y, u.head - past)).r;
        float heat = saturate((level - 0.14) / 0.76);
        color = mix(u.colors[0].rgb * 0.03 + 0.008, u.colors[0].rgb * 0.55, smoothstep(0.0, 0.42, heat));
        color = mix(color, palette(u, (heat - 0.36) * 1.5), smoothstep(0.3, 0.62, heat));
        color = mix(color, float3(1), smoothstep(0.88, 1.0, heat) * 0.8);
    }
    return finish(color, in.position.xy);
}

// MARK: Analyser

static float rowAt(constant float2 *levels, float x, int part) {
    float along = clamp(x * rowCount - 0.5, 0.0, float(rowCount - 1));
    int i = min(int(along), rowCount - 2);
    return mix(levels[i][part], levels[i + 1][part], along - i);
}

fragment float4 analyzer(Pixel in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float2 *levels [[buffer(3)]]) {
    float2 p = in.position.xy / u.scale;
    float2 from = float2(u.insets.y, u.insets.x), space = u.size - from - u.insets.wz;
    float2 at = (p - from) / space;
    float3 color = u.colors[0].rgb * 0.02 + 0.012;
    if (at.x < 0 || at.x > 1 || at.y < 0 || at.y > 1) return finish(color, in.position.xy);
    float up = 1 - at.y, pixel = 1 / (space.x * u.scale);
    float level = rowAt(levels, at.x, 0), peak = rowAt(levels, at.x, 1);
    float2 slope = float2(rowAt(levels, at.x + 2 * pixel, 0) - rowAt(levels, at.x - 2 * pixel, 0),
                          rowAt(levels, at.x + 2 * pixel, 1) - rowAt(levels, at.x - 2 * pixel, 1)) * space.y * u.scale / 4;
    float2 d = abs(float2(level, peak) - up) * space.y / sqrt(1 + slope * slope);
    if (up < level) color += palette(u, 0.1 + 0.9 * up) * (0.16 + 0.5 * up / max(level, 0.05));
    color = mix(color, palette(u, 0.45 + 0.55 * level), saturate((0.9 - d.x) * u.scale + 0.5) * metal::step(0.004, level));
    color = mix(color, mix(palette(u, 0.9), float3(1), 0.3), saturate((0.55 - d.y) * u.scale + 0.5) * 0.6 * metal::step(0.004, peak));
    return finish(color, in.position.xy);
}
"""#
}
