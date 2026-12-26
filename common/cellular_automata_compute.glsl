#ifndef WORK_GROUP_SIZE_X
#error "WORK_GROUP_SIZE_X undefined"
#endif

#ifndef WORK_GROUP_SIZE_Y
#error "WORK_GROUP_SIZE_Y undefined"
#endif

#ifndef WORK_GROUP_SIZE_Z
#error "WORK_GROUP_SIZE_Z undefined"
#endif

#ifndef SWAP_TEXTURE_FORMAT
#error "SWAP_TEXTURE_FORMAT undefined"
#endif

#ifndef BIND_TEXTURE_FORMAT
#error "BIND_TEXTURE_FORMAT undefined"
#endif

layout(BIND_TEXTURE_FORMAT) uniform readonly image2D bind_texture;
layout(SWAP_TEXTURE_FORMAT) uniform readonly image2D input_texture;
layout(SWAP_TEXTURE_FORMAT) uniform writeonly image2D output_texture;

// center, top, top right, right, bottom right,
// bottom, bottom left, left, top left
const ivec2 neighbor_offsets[9] = ivec2[9](
ivec2( 0,  0),
ivec2( 0, -1),
ivec2( 1, -1),
ivec2( 1,  0),
ivec2( 1,  1),
ivec2( 0,  1),
ivec2(-1,  1),
ivec2(-1,  0),
ivec2(-1, -1)
);

// layout: vec4(x_offset (px), y_offset (px), opacity (float), unusued)
vec4[9] cellular_routine(
    vec4 cell_center,
    vec4 image_center,
    vec4 cells[9],
vec4 images[9]
) {
    return cells;
}

layout (local_size_x = WORK_GROUP_SIZE_X, local_size_y = WORK_GROUP_SIZE_Y, local_size_z = WORK_GROUP_SIZE_Z) in;
void computemain() {
    ivec2 image_size = imageSize(bind_texture);
    ivec2 position = ivec2(gl_GlobalInvocationID.xy);

    if (any(greaterThanEqual(position, image_size))) return;

    vec4 cells[9];
    vec4 images[9];

    for (int i = 0; i < 9; ++i) {
        ivec2 neighbor = position + neighbor_offsets[i];
        if (any(lessThan(neighbor, ivec2(0))) || any(greaterThanEqual(neighbor, image_size))) continue;
        cells[i] = imageLoad(input_texture, neighbor);
        images[i] = imageLoad(bind_texture, neighbor);
    }

    vec4 result[9] = cellular_routine(cells[0], images[0], cells, images);

    for (int i = 0; i < 9; ++i) {
        ivec2 neighbor = position + neighbor_offsets[i];
        if (any(lessThan(neighbor, ivec2(0))) || any(greaterThanEqual(neighbor, image_size))) continue;
        imageStore(output_texture, neighbor, result[i]);
    }
}
