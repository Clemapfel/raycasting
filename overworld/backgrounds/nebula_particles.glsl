#ifndef IS_BLOOM
#error "IS_BLOOM undefined, should be 0 or 1"
#endif

#ifdef VERTEX

// sic, locations start at 3
layout (location = 3) in vec3 offset;
layout (location = 4) in float scale;
layout (location = 5) in vec4 rotation; // quaternion, normalized
layout (location = 6) in vec4 color;

// quaternion must be normalized
vec3 rotate(vec3 vector, vec4 quaternion)
{
    vec3 uv = cross(quaternion.xyz, vector);
    return vector + 2.0 * (quaternion.w * uv + cross(quaternion.xyz, uv));
}

#if IS_BLOOM != 1
layout (location = 7) in vec4 spin; // axis (normalized), speed
uniform float rotation_time;
#endif

// camera-local box that particle centers wrap inside of
uniform vec2 wrap_min;
uniform vec2 wrap_size;

vec3 wrap(vec3 position)
{
    vec2 local = position.xy - wrap_min;
    vec2 n_wraps = floor(local / wrap_size);

    // wrapping along one axis scrambles the other, so patterns do not repeat
    local += n_wraps.yx * wrap_size * 0.6180339887;
    return vec3(wrap_min + mod(local, wrap_size), position.z);
}

varying vec3 world_position;
varying vec4 vertex_color;

vec4 position(mat4 transform_projection, vec4 vertex_position)
{
    vec3 dxyz = vertex_position.xyz;

    dxyz *= scale * vec3(1.0, -1.0, 1.0);

    #if IS_BLOOM != 1
    // equivalent to rotating by (rotation * spin_quaternion)
    float half_angle = 0.5 * rotation_time * spin.w;
    dxyz = rotate(dxyz, vec4(spin.xyz * sin(half_angle), cos(half_angle)));
    dxyz = rotate(dxyz, rotation);
    #endif

    dxyz += wrap(offset);

    world_position = dxyz;
    vertex_color = color;

    return transform_projection * vec4(dxyz, vertex_position.w);
}

#endif

#ifdef PIXEL
varying vec3 world_position;
varying vec4 vertex_color;

uniform float intensity;

vec4 effect(vec4 color, sampler2D tex, vec2 texture_coords, vec2 screen_coords) {

    #if IS_BLOOM == 1
    vec4 result = intensity * color * vertex_color * texture(tex, texture_coords);
    return result;
    #else
    // outline: gaussian(length(uv), 2.5) thresholded to [0.3, 0.7].
    // It is exactly 0 for most of each face, so skip it there
    float edge = 0.0;
    float distance_squared = dot(texture_coords, texture_coords);
    if (distance_squared < 0.046) // where gaussian > 0.3
    edge = smoothstep(0.3, 0.7, exp(-26.17994 * distance_squared)); // 4 * PI / 3 * 2.5^2

    const vec3 light_direction = vec3(0.2, -1.0, 0.0);
    const float ambient_strength = 0.35;

    vec3 normal = normalize(cross(dFdx(world_position), dFdy(world_position)));
    vec3 light_dir = normalize(light_direction);

    float diffuse = max(dot(normal, light_dir), 0.0);
    float front_light = 0.6 * min(ambient_strength + diffuse, 1.0);
    return color * vec4(intensity * (edge + front_light) * vertex_color.rgb, 1.0);
    #endif
}

#endif