//!HOOK MAIN
//!BIND HOOKED
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC Anime4K | Sobel ink restoration and thinning

#define SR_SHARPEN 0.450000

float inkY(vec2 delta) {
    return dot(HOOKED_texOff(delta).rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float y = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    float nw = inkY(vec2(-1,-1)), n = inkY(vec2(0,-1)), ne = inkY(vec2(1,-1));
    float w  = inkY(vec2(-1, 0)),                        e = inkY(vec2(1, 0));
    float sw = inkY(vec2(-1, 1)), s = inkY(vec2(0, 1)), se = inkY(vec2(1, 1));
    vec2 g = vec2(ne + 2.0*e + se - nw - 2.0*w - sw,
                  sw + 2.0*s + se - nw - 2.0*n - ne) * 0.25;
    float edge = length(g);
    vec2 normal = g / max(edge, 1e-5);
    float light = inkY(normal);
    float dark = inkY(-normal);
    // Lift the shoulders of a broad stroke while retaining its dark center.
    float phase = clamp((y - dark) / max(light - dark, 1e-4), 0.0, 1.0);
    float thin = (light - y) * smoothstep(0.12, 0.55, phase) * smoothstep(0.04, 0.32, edge);
    float ridge = max(0.0, max(min(n, s), min(w, e)) - y);
    float restore = min(ridge * 0.18, max(y, 0.0));
    c.rgb += (thin * 0.30 - restore) * (0.45 + 0.75 * SR_SHARPEN);
    return c;
}

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH HOOKED.w 2 *
//!HEIGHT HOOKED.h 2 *
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC Anime4K | Directional 2x interpolation

float lineY(vec4 c) {
    return dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec4 hook() {
    vec2 pixel = HOOKED_pos * HOOKED_size - 0.5;
    vec2 base = (floor(pixel) + 0.5) * HOOKED_pt;
    vec2 f = fract(pixel);
    vec4 a = HOOKED_tex(base);
    vec4 b = HOOKED_tex(base + vec2(HOOKED_pt.x, 0.0));
    vec4 c = HOOKED_tex(base + vec2(0.0, HOOKED_pt.y));
    vec4 d = HOOKED_tex(base + HOOKED_pt);
    float ad = abs(lineY(a) - lineY(d));
    float bc = abs(lineY(b) - lineY(c));
    vec4 linearColor = mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    // Use triangles sharing the less discontinuous diagonal.
    vec4 twist = a - b - c + d;
    float diagonal = ad < bc ? min(f.x, f.y) : max(f.x + f.y - 1.0, 0.0);
    vec4 directed = linearColor + (diagonal - f.x * f.y) * twist;
    float certainty = abs(ad - bc) / (ad + bc + 0.02);
    vec4 value = mix(linearColor, directed, certainty);
    vec4 lo = min(min(a, b), min(c, d));
    vec4 hi = max(max(a, b), max(c, d));
    return clamp(value, lo, hi);
}
