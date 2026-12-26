// hodgepodge machine parameters, matching HodgepodgeSystem defaults
const int BZ_MAX_STATE = 100;
const float BZ_K1 = 2.0;
const float BZ_K2 = 3.0;
const int BZ_G = 34;
const float BZ_RANDOM_SEED = 12.0;

float bz_hash_cell(ivec2 cell) {
    vec2 p = vec2(cell);
    float value = sin(dot(p, vec2(127.1, 311.7)) + BZ_RANDOM_SEED) * 43758.5453;
    return fract(value);
}

int bz_initial_state(ivec2 cell) {
    return int(floor(bz_hash_cell(cell) * float(BZ_MAX_STATE + 1)));
}

ivec2 bz_wrap_position(ivec2 position, ivec2 size) {
    return ivec2(
    (position.x % size.x + size.x) % size.x,
    (position.y % size.y + size.y) % size.y
    );
}

layout(SWAP_TEXTURE_FORMAT) uniform readonly image2D input_texture;
layout(SWAP_TEXTURE_FORMAT) uniform writeonly image2D output_texture;
layout(STATE_TEXTURE_FORMAT) uniform readonly image2D input_state_texture;
layout(STATE_TEXTURE_FORMAT) uniform writeonly image2D output_state_texture;

uniform float tick;

layout (local_size_x = WORK_GROUP_SIZE_X, local_size_y = WORK_GROUP_SIZE_Y, local_size_z = WORK_GROUP_SIZE_Z) in;

int bz_read_state(ivec2 position, ivec2 size) {
    ivec2 wrapped_position = bz_wrap_position(position, size);

    // the first generation uses a deterministic random grid, like the python reference
    if (tick < 0.5) {
        return bz_initial_state(wrapped_position);
    }

    float stored_state = imageLoad(input_state_texture, wrapped_position).r;
    return int(floor(stored_state + 0.5));
}

void computemain() {
    ivec2 size = imageSize(input_texture);
    ivec2 position = ivec2(gl_GlobalInvocationID.xy);

    if (any(greaterThanEqual(position, size))) return;

    int current_state = bz_read_state(position, size);
    int infected_neighbors = 0;
    int ill_neighbors = 0;
    int neighborhood_sum = current_state;

    // count the eight surrounding cells and include the center in the state sum
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;

            int neighbor_state = bz_read_state(position + ivec2(x, y), size);
            neighborhood_sum += neighbor_state;

            if (neighbor_state > 0 && neighbor_state < BZ_MAX_STATE) {
                infected_neighbors += 1;
            } else if (neighbor_state >= BZ_MAX_STATE) {
                ill_neighbors += 1;
            }
        }
    }

    int next_state;
    if (current_state <= 0) {
        int infection = int(floor(float(infected_neighbors) / BZ_K1));
        int illness = int(floor(float(ill_neighbors) / BZ_K2));
        next_state = infection + illness;
    } else if (current_state >= BZ_MAX_STATE) {
        next_state = 0;
    } else {
        int average_state = int(floor(
        float(neighborhood_sum) / float(infected_neighbors + ill_neighbors + 1)
        ));
        next_state = average_state + BZ_G;
    }

    next_state = clamp(next_state, 0, BZ_MAX_STATE);

    imageStore(output_state_texture, position, vec4(float(next_state), 0.0, 0.0, 0.0));

    // preserve displacement and opacity; use alpha to expose the normalized automaton state
    vec4 visual_state = imageLoad(input_texture, position);
    visual_state.a = float(next_state) / float(BZ_MAX_STATE);
    imageStore(output_texture, position, visual_state);
}
