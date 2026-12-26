#ifdef PIXEL

uniform sampler2D bind_texture;
uniform sampler2D swap_texture;

vec4 effect(vec4 _1, sampler2D _2, vec2 texture_coords, vec2 frag_position) {
    vec4 bind = texture(bind_texture, texture_coords);
    vec4 state = texture(swap_texture, texture_coords);
    return bind;
}

#endif