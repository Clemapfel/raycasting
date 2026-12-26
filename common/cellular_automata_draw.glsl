#ifdef PIXEL

uniform sampler2D bind_texture;
uniform sampler2D swap_texture; // has to use linear filtering

#ifndef BLUR_RADIUS
#define BLUR_RADIUS 1 // in cells, 1 -> 3x3 box
#endif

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

vec4 effect(vec4 color, sampler2D _tex, vec2 texture_coords, vec2 frag_position) {
    ivec2 size = textureSize(swap_texture, 0);
    // texelFetch ignores the repeat mode, so tile the cell index manually
    ivec2 cell = min(ivec2(fract(texture_coords) * vec2(size)), size - 1);

    // displacement is read from the exact cell: blending the offsets of unrelated
    // particles would point at a position neither of them came from
    vec2 displacement = texelFetch(swap_texture, cell, 0).xy;

    // opacity and hue are interpolated between cells
    vec4 state = texture(swap_texture, texture_coords);

    #ifdef BLUR
    vec2 texel = 1.0 / vec2(size);
    float sum = 0.0;
    for (int x = -BLUR_RADIUS; x <= BLUR_RADIUS; ++x) {
        for (int y = -BLUR_RADIUS; y <= BLUR_RADIUS; ++y) {
            sum += texture(swap_texture, texture_coords + vec2(x, y) * texel).a;
        }
    }

    float width = float(2 * BLUR_RADIUS + 1);
    state.a = sum / (width * width);
    #endif

    // preserve the particle offset
    vec2 bind_size = vec2(textureSize(bind_texture, 0));
    vec2 offset = floor(displacement * bind_size / vec2(size) + 0.5);
    vec2 origin_uv = texture_coords - offset / bind_size;

    vec4 pixel = texture(bind_texture, origin_uv);
    pixel.a *= state.z;

    // remap the simulation hue into the desired lch hue range
    vec3 lch = vec3(0.8, 1.0, 0.0); //rgb_to_lch(pixel.rgb);
    lch.z = state.a * mix(0.8, 1.2, clamp(state.a, 0.0, 1.0));

    pixel.rgb = lch_to_rgb(lch);

    return pixel * color;
}

#endif