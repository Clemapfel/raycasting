#ifdef PIXEL

uniform sampler2D bind_texture;
uniform sampler2D swap_texture; // requires linear filtering

#ifndef BLUR_RADIUS
//#define BLUR_RADIUS 1 // in cells, 1 -> 3x3 box
#endif

uniform bool use_toast;
uniform float elapsed;

vec3 oklab_to_srgb(vec3 c) {
    float l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z;
    float m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z;
    float s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z;
    l = l * l * l; m = m * m * m; s = s * s * s;

    vec3 rgb = clamp(vec3(
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    ), 0.0, 1.0);

    return mix(12.92 * rgb, 1.055 * pow(rgb, vec3(1.0 / 2.4)) - 0.055,
    step(vec3(0.0031308), rgb));
}
vec3 ferroin(float t) {
    vec2 HUE       = vec2(-25, 180.0) + elapsed * 45.0;  // degrees: red -> violet -> blue -> cyan
    const vec2 LIGHTNESS = vec2(0.25, 0.93);    // OKLab L: dark -> pale
    const float CHROMA   = 0.16;                // peak chroma

    float x = clamp(t, 0.0, 1.0);

    float L = mix(LIGHTNESS.x, LIGHTNESS.y, x);
    float h = radians(mix(HUE.x, HUE.y, x));
    // chroma envelope: moderate at the dark end, peaks in the middle, pale at the light end
    float C = CHROMA * sin(3.14159265 * mix(0.2, 0.9, x));

    return oklab_to_srgb(vec3(L, C * cos(h), C * sin(h)));
}

vec3 rgb_to_lch(vec3 rgb) {
    float R = clamp(rgb.r, 0.0, 1.0);
    float G = clamp(rgb.g, 0.0, 1.0);
    float B = clamp(rgb.b, 0.0, 1.0);

    R = (R <= 0.04045) ? R / 12.92 : pow((R + 0.055) / 1.055, 2.4);
    G = (G <= 0.04045) ? G / 12.92 : pow((G + 0.055) / 1.055, 2.4);
    B = (B <= 0.04045) ? B / 12.92 : pow((B + 0.055) / 1.055, 2.4);

    float X = R * 0.4124 + G * 0.3576 + B * 0.1805;
    float Y = R * 0.2126 + G * 0.7152 + B * 0.0722;
    float Z = R * 0.0193 + G * 0.1192 + B * 0.9505;

    X /= 0.95047;
    Z /= 1.08883;

    float epsilon = 0.008856;
    float kappa = 903.3;

    float fx = (X > epsilon) ? pow(X, 1.0 / 3.0) : (kappa * X + 16.0) / 116.0;
    float fy = (Y > epsilon) ? pow(Y, 1.0 / 3.0) : (kappa * Y + 16.0) / 116.0;
    float fz = (Z > epsilon) ? pow(Z, 1.0 / 3.0) : (kappa * Z + 16.0) / 116.0;

    float L = 116.0 * fy - 16.0;
    float a = 500.0 * (fx - fy);
    float b = 200.0 * (fy - fz);

    float C = sqrt(a * a + b * b);
    float H = degrees(atan(b, a));

    if (H < 0.0) H += 360.0;

    return vec3(L / 100.0, C / 100.0, H / 360.0);
}

vec3 lch_to_rgb(vec3 lch) {
    float L = lch.x * 100.0;
    float C = lch.y * 100.0;
    float H = lch.z * 6.28318530718;

    float a = C * cos(H);
    float b = C * sin(H);

    float fy = (L + 16.0) / 116.0;
    float fx = fy + a / 500.0;
    float fz = fy - b / 200.0;

    float epsilon = 0.008856;
    float kappa = 903.3;

    float fx3 = fx * fx * fx;
    float fy3 = fy * fy * fy;
    float fz3 = fz * fz * fz;

    float X = (fx3 > epsilon) ? fx3 : (116.0 * fx - 16.0) / kappa;
    float Y = (fy3 > epsilon) ? fy3 : (116.0 * fy - 16.0) / kappa;
    float Z = (fz3 > epsilon) ? fz3 : (116.0 * fz - 16.0) / kappa;

    X *= 0.95047;
    Z *= 1.08883;

    float R = X * 3.2406 - Y * 1.5372 - Z * 0.4986;
    float G = -X * 0.9689 + Y * 1.8758 + Z * 0.0415;
    float B = X * 0.0557 - Y * 0.2040 + Z * 1.0570;

    R = (R <= 0.0031308) ? 12.92 * R : 1.055 * pow(max(R, 0.0), 1.0 / 2.4) - 0.055;
    G = (G <= 0.0031308) ? 12.92 * G : 1.055 * pow(max(G, 0.0), 1.0 / 2.4) - 0.055;
    B = (B <= 0.0031308) ? 12.92 * B : 1.055 * pow(max(B, 0.0), 1.0 / 2.4) - 0.055;

    return clamp(vec3(R, G, B), 0.0, 1.0);
}

// calculate the median of a 9x9 neighborhood
float median_blur_9x9(sampler2D tex, ivec2 center, ivec2 size) {
    float samples[81];
    int count = 0;

    // collect the 9x9 neighborhood
    for (int y = -4; y <= 4; ++y) {
        for (int x = -4; x <= 4; ++x) {
            int sx = ((center.x + x) % size.x + size.x) % size.x;
            int sy = ((center.y + y) % size.y + size.y) % size.y;

            vec2 uv = (vec2(sx, sy) + vec2(0.5)) / vec2(size);
            samples[count++] = texture(tex, uv).a;
        }
    }

    // sort the samples using insertion sort
    for (int i = 1; i < 81; ++i) {
        float value = samples[i];
        int j = i - 1;

        for (; j >= 0; --j) {
            if (samples[j] <= value) {
                break;
            }

            samples[j + 1] = samples[j];
        }

        samples[j + 1] = value;
    }

    return samples[40];
}

// calculate catmull-rom interpolation weights
vec4 catmull_rom_weights(float t) {
    float t2 = t * t;
    float t3 = t2 * t;

    return vec4(
    -0.5 * t + t2 - 0.5 * t3,
    1.0 - 2.5 * t2 + 1.5 * t3,
    0.5 * t + 2.0 * t2 - 1.5 * t3,
    -0.5 * t2 + 0.5 * t3
    );
}

// reconstruct the automaton alpha channel using bicubic interpolation
float sample_alpha_cubic(sampler2D tex, vec2 uv, ivec2 size) {
    vec2 p = fract(uv) * vec2(size) - 0.5;

    ivec2 base = ivec2(floor(p));
    vec2 f = fract(p);

    vec4 wx = catmull_rom_weights(f.x);
    vec4 wy = catmull_rom_weights(f.y);

    float result = 0.0;
    float local_min = 1.0;
    float local_max = 0.0;

    for (int y = 0; y < 4; ++y) {
        for (int x = 0; x < 4; ++x) {
            ivec2 q = base + ivec2(x - 1, y - 1);

            q = (q % size + size) % size;

            float value = texelFetch(tex, q, 0).a;

            result += value * wx[x] * wy[y];

            local_min = min(local_min, value);
            local_max = max(local_max, value);
        }
    }

    // prevent cubic interpolation overshoot
    return clamp(result, local_min, local_max);
}

float dirac(float x) {
    float a = 0.045 * exp(log(1.0 / 0.045 + 1.0) * x) - 0.045;
    float b = 0.045 * exp(log(1.0 / 0.045 + 1.0) * (1.0 - x)) - 0.045;

    const float t = 5.81894409826698685315796808094;

    return t * min(a, b);
}

vec4 effect(vec4 color, sampler2D _tex, vec2 texture_coords, vec2 frag_position) {
    ivec2 size = textureSize(swap_texture, 0);

    // find the current automaton cell
    ivec2 cell = min(
    ivec2(fract(texture_coords) * vec2(size)),
    size - 1
    );

    // only alpha is needed from a filtered sample; offsets are fetched per cell below
    vec4 state = vec4(0.0);

    // reconstruct alpha using bicubic interpolation
    state.a = sample_alpha_cubic(
    swap_texture,
    texture_coords,
    size
    );

    #ifdef BLUR
    // optionally replace bicubic reconstruction with median filtering
    state.a = median_blur_9x9(swap_texture, cell, size);
    #endif

    // swap_texture.gb holds each cell's offset (in cells) from its seed.
    // neighboring cells can belong to different seeds, so look up bind_texture
    // once per cell and blend the colors instead of blending the offsets.
    vec2 p = fract(texture_coords) * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(p));
    vec2 f = fract(p);

    vec4 pixel = vec4(0.0);

    for (int y = 0; y <= 1; ++y) {
        for (int x = 0; x <= 1; ++x) {
            ivec2 q = (base + ivec2(x, y) + size) % size;
            vec4 data = texelFetch(swap_texture, q, 0).rgba;
            vec2 offset = data.gb * data.a;
            vec2 source_uv = fract(texture_coords - offset / vec2(size));
            float weight = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);

            pixel += texture(bind_texture, source_uv) * weight;
        }
    }

    // apply opacity
    pixel.a *= state.a;

    const float state_mid = 0.1;
    const float state_eps = 0.05;
    
    // apply the dirac response curve to the reconstructed state
    // apply the dirac response curve and shape it into a line
    float u = state.a;
    state.a = dirac(state.a);
    //state.a =

    // remap the simulation hue into the desired lch hue range
    vec3 lch = vec3(mix(mix(0.4, 0.9, state.a), 1.0, 0.0));

    lch.z = mix(0.0, 1.0, clamp(state.a, 0.0, 1.0));

    if (use_toast) {}
    else {
        vec2 px = 1.0 / vec2(size);
        float dx = texture(swap_texture, fract(texture_coords + vec2(px.x, 0.0))).a
        - texture(swap_texture, fract(texture_coords - vec2(px.x, 0.0))).a;
        float dy = texture(swap_texture, fract(texture_coords + vec2(0.0, px.y))).a
        - texture(swap_texture, fract(texture_coords - vec2(0.0, px.y))).a;

        vec3 normal = normalize(vec3(-dx * 2.0, -dy * 2.0, 1.0)); // 2.0 = relief strength
        float light = dot(normal, normalize(vec3(-0.5, -0.5, 0.7)));

        pixel.rgb = ferroin(dirac(u)) * (0.35 + 0.65 * max(light, 0.0));
    }

    return pixel;
}

#endif