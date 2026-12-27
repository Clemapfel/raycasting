// self-contained Softology / Gerhardt-Schuster Hodgepodge compute shader.
// equation parameters are compile-time floating-point constants.
// no include preprocessing is needed.
// q is the maximum cell state; valid states are the integers 0..q.
// q, k1, k2, and g must have whole-number values.
// k1 and k2 must be positive.

// state texture channel layout:
// R: current automaton state.
// G: x offset from the originating seed, in cells.
// B: y offset from the originating seed, in cells.
// A: cumulative absolute state movement across generations.

// swap texture channel layout:
// R: preserved.
// G, B: copy of the x, y offsets, read by the draw shader.
// A: eased normalized automaton state.
// SWAP_TEXTURE_FORMAT and STATE_TEXTURE_FORMAT must be signed float formats.

const float BZ_Q = 150.0;
const float BZ_K1 = 2.0;
const float BZ_K2 = 3.0;
const float BZ_G = 10.0;

// initialization: random states in the interior, with a healthy border.
// 0.125 gives a 64-cell border on a 512x512 grid.
const float BZ_INITIAL_BORDER_FRACTION = 0.0;
const float BZ_RANDOM_SEED = 200.0;

// probability that any individual cell becomes an initial infection.
const float BZ_INITIAL_SEED_DENSITY = 0.0074;

// initial infection states are randomly distributed between 1 and this value.
const float BZ_INITIAL_SEED_STATE_MAX = 8.0;

// visual easing speed in inverse seconds. the automaton state remains integer-exact.
const float BZ_VISUAL_SPEED = 1.0;

float bz_hash_cell(ivec2 cell) {
    vec2 p = vec2(cell);
    float value = sin(dot(p, vec2(127.1, 311.7)) + BZ_RANDOM_SEED) * 43758.5453;
    return fract(value);
}

int bz_initial_state(ivec2 cell, ivec2 size) {
    int border_x = int(floor(float(size.x) * BZ_INITIAL_BORDER_FRACTION));
    int border_y = int(floor(float(size.y) * BZ_INITIAL_BORDER_FRACTION));

    bool in_border =
    cell.x < border_x || cell.x >= size.x - border_x ||
    cell.y < border_y || cell.y >= size.y - border_y;

    if (in_border) return 0;

    // independently determine whether this cell becomes an initial seed.
    float seed_probability = bz_hash_cell(cell);

    if (seed_probability >= clamp(BZ_INITIAL_SEED_DENSITY, 0.0, 1.0)) {
        return 0;
    }

    // independently randomize the initial infection state.
    float state_random = bz_hash_cell(cell + ivec2(173, 419));

    int max_seed_state = min(int(BZ_Q), int(BZ_INITIAL_SEED_STATE_MAX));

    return 1 + int(floor(state_random * float(max_seed_state)));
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

// generation is incremented only after a dispatch that advances the automaton.
uniform int generation;

// true advances one discrete automaton generation; false performs visual easing only.
uniform bool advance_generation;

// true initializes alpha directly from the current state on the first dispatch after clear.
uniform bool initialize_visual;

// elapsed rendered-frame time in seconds. pass zero on simulation catch-up dispatches.
uniform float delta_time;

layout(
local_size_x = WORK_GROUP_SIZE_X,
local_size_y = WORK_GROUP_SIZE_Y,
local_size_z = WORK_GROUP_SIZE_Z
) in;

int bz_read_state(ivec2 position, ivec2 size) {
    ivec2 wrapped_position = bz_wrap_position(position, size);

    if (generation == 0) {
        return bz_initial_state(wrapped_position, size);
    }

    float stored_state = imageLoad(input_state_texture, wrapped_position).r;
    return clamp(int(floor(stored_state + 0.5)), 0, int(BZ_Q));
}

// random tie-breaker, so equally strong parents don't bias waves in scan order.
uint bz_priority(ivec2 cell) {
    uint h = uint(cell.x) * 1597334673u
    ^ uint(cell.y) * 3812015801u
    ^ uint(generation) * 2798796415u;
    h *= 1274126177u;
    return h ^ (h >> 16);
}

void computemain() {
    ivec2 size = imageSize(input_texture);
    ivec2 position = ivec2(gl_GlobalInvocationID.xy);

    // dispatch dimensions are rounded up to whole workgroups.
    if (any(greaterThanEqual(position, size))) return;

    int current_state = bz_read_state(position, size);
    int next_state = current_state;

    // offset = this cell's position minus its seed's position (unwrapped).
    vec2 offset = vec2(0.0);
    float cumulative_movement = 0.0;

    if (generation > 0) {
        vec4 previous_state = imageLoad(input_state_texture, position);
        offset = previous_state.gb;
        cumulative_movement = max(previous_state.a, 0.0);
    }

    if (advance_generation) {
        int infected_neighbors = 0;
        int ill_neighbors = 0;
        int neighborhood_sum = current_state;

        // the strongest non-healthy neighbor is treated as the "parent".
        int parent_state = 0;
        uint parent_priority = 0u;
        vec2 parent_offset = vec2(0.0);

        // Moore neighborhood: count and sum the eight surrounding cells.
        for (int y = -1; y <= 1; ++y) {
            for (int x = -1; x <= 1; ++x) {
                if (x == 0 && y == 0) continue;

                ivec2 direction = ivec2(x, y);
                ivec2 neighbor = bz_wrap_position(position + direction, size);
                int neighbor_state = bz_read_state(neighbor, size);
                neighborhood_sum += neighbor_state;

                if (neighbor_state == int(BZ_Q)) {
                    ill_neighbors += 1;
                } else if (neighbor_state > 0) {
                    infected_neighbors += 1;
                }

                if (current_state == 0 && neighbor_state > 0) {
                    uint priority = bz_priority(neighbor);

                    if (neighbor_state > parent_state ||
                    (neighbor_state == parent_state && priority > parent_priority)) {
                        parent_state = neighbor_state;
                        parent_priority = priority;

                        vec2 neighbor_offset = generation > 0
                        ? imageLoad(input_state_texture, neighbor).gb
                        : vec2(0.0);

                        parent_offset = neighbor_offset - vec2(direction);
                    }
                }
            }
        }

        if (current_state == 0) {
            // healthy: floor(infected / k1) + floor(ill / k2).
            next_state = int(floor(float(infected_neighbors) / BZ_K1))
            + int(floor(float(ill_neighbors) / BZ_K2));

            // newly infected cells inherit their parent's lineage.
            if (next_state > 0) offset = parent_offset;
        } else if (current_state == int(BZ_Q)) {
            // ill cells become healthy, keeping their offset so fading
            // pixels don't jump back to their own position.
            next_state = 0;
        } else {
            // infected: floor(sum / (infected + ill + 1)) + g.
            int divisor = infected_neighbors + ill_neighbors + 1;
            next_state = int(floor(float(neighborhood_sum) / float(divisor)))
            + int(BZ_G);
        }

        next_state = clamp(next_state, 0, int(BZ_Q));

        // accumulate absolute state changes only when advancing the automaton.
        cumulative_movement += float(abs(next_state - current_state));
    }

    imageStore(
    output_state_texture,
    position,
    vec4(float(next_state), offset, cumulative_movement)
    );

    // preserve R, publish the offsets in GB, and ease alpha.
    vec4 visual_state = imageLoad(input_texture, position);
    visual_state.gb = offset;

    float target_visual_state = float(next_state) / BZ_Q;

    if (initialize_visual) {
        visual_state.a = target_visual_state;
    } else {
        // delta_time is seconds, so BZ_VISUAL_SPEED has units of inverse seconds.
        float visual_response = 1.0 - exp(-BZ_VISUAL_SPEED * max(delta_time, 0.0));
        visual_state.a = mix(visual_state.a, target_visual_state, visual_response);
    }

    imageStore(output_texture, position, visual_state);
}