/* SPDX-License-Identifier: MIT -- private independently authored graphics ABI. */
#ifndef MINE_GFX_H
#define MINE_GFX_H
#include "mine_msl.h"
#include "mine_air.h"
#include "mine_air_render.h"
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct mine_gfx_device mine_gfx_device;
typedef struct mine_gfx_peer_wake mine_gfx_peer_wake;
typedef struct mine_gfx_buffer mine_gfx_buffer;
typedef struct mine_gfx_target mine_gfx_target;
typedef struct mine_gfx_heap mine_gfx_heap;
typedef struct mine_gfx_pipeline mine_gfx_pipeline;
typedef struct mine_gfx_group mine_gfx_group;
typedef struct mine_gfx_command mine_gfx_command;
typedef struct mine_gfx_event mine_gfx_event;
typedef struct mine_gfx_pass_fence mine_gfx_pass_fence;
typedef struct mine_gfx_compute_pipeline mine_gfx_compute_pipeline;
typedef struct mine_gfx_pipeline_archive mine_gfx_pipeline_archive;
enum {
    MINE_GFX_OK = 0,
    MINE_GFX_INVALID = 1,
    MINE_GFX_UNSUPPORTED = 2,
    MINE_GFX_FAILED = 3,
    MINE_GFX_TIMEOUT = 4,
    MINE_GFX_ARCHIVE_MISS = 5
};
typedef struct {
    mine_gfx_pipeline_archive *const *archives;
    size_t count;
    uint32_t capture, strict;
} mine_gfx_archive_use;
int mine_gfx_archive_create(mine_gfx_device *,const void *,size_t,mine_gfx_pipeline_archive **,char *,size_t);
int mine_gfx_archive_data(mine_gfx_pipeline_archive *,void *,size_t,size_t *,char *,size_t);
void mine_gfx_archive_destroy(mine_gfx_pipeline_archive *);
enum {
    MINE_GFX_VALIDATION = 1,
    MINE_GFX_VERTEX_BUFFER = 1,
    MINE_GFX_CONSTANT_BUFFER = 2,
    MINE_GFX_STORAGE_BUFFER = 4,
    MINE_GFX_PRIVATE_BUFFER = 8,
    MINE_GFX_INDIRECT_BUFFER = 16,
    MINE_GFX_INDEX_BUFFER = 32,
    MINE_GFX_READBACK = 1,
    MINE_GFX_EXTERNAL = 2,
    MINE_GFX_VIDEO_DECODE = 4,
    MINE_GFX_EXTERNAL_OPTIONAL = 8 /* try external targets; retain ordinary images when unavailable */
};
enum {
    MINE_GFX_ENCODING = 0,
    MINE_GFX_SUBMITTED = 1,
    MINE_GFX_COMPLETED = 2,
    MINE_GFX_COMMAND_FAILED = 3
};
enum {
    MINE_GFX_COLOR_LOAD = 1u << 1,
    MINE_GFX_COLOR_LOAD_DONT_CARE = 1u << 2,
    MINE_GFX_COLOR_STORE_DONT_CARE = 1u << 3
};
typedef struct mine_gfx_info {
    char name[256];
    uint32_t vendor, device, api_version, driver_version;
} mine_gfx_info;
typedef struct mine_gfx_capabilities {
    uint64_t recommended_working_set_bytes;
    uint64_t max_buffer_bytes;
    uint32_t feature_flags;
    uint32_t max_texture_dimension_2d;
} mine_gfx_capabilities;
enum {
    MINE_GFX_CAP_UNIFIED_MEMORY = 1u << 0,
    MINE_GFX_CAP_BC_COMPRESSION = 1u << 1,
    MINE_GFX_CAP_FLOAT32_FILTERING = 1u << 2,
    MINE_GFX_CAP_FLOAT32_MSAA = 1u << 3,
    MINE_GFX_CAP_SHADER_DRAW_PARAMS = 1u << 4,
    MINE_GFX_CAP_READ_WRITE_TIER2 = 1u << 5,
    MINE_GFX_CAP_DEPTH_CLAMP = 1u << 6,
    MINE_GFX_CAP_ANISOTROPY = 1u << 7,
    MINE_GFX_CAP_QUERY_TEXTURE_LOD = 1u << 8,
};
typedef struct mine_gfx_stats {
    uint64_t pipeline_creates, pipeline_hits, buffer_creates, target_creates, group_creates;
    uint64_t command_creates, queue_submits, draws, fence_waits, completion_polls, inflight;
    uint32_t validation_errors, reserved;
} mine_gfx_stats;
typedef struct mine_gfx_timing {
    uint64_t encode_ns, submit_ns, wait_ns;
} mine_gfx_timing;
typedef struct mine_gfx_vertex_attribute {
    uint32_t location, components, offset, reserved;
} mine_gfx_vertex_attribute;
/* Renderer-internal shader fetch descriptor for a Metal vertex-buffer slot. */
#define MINE_GFX_VERTEX_FETCH_BINDING_BASE 32u
/* The attribute's reserved word optionally describes its vertex stream.
 * Without an explicit stride it uses the pipeline's legacy binding 0. */
enum {
    MINE_GFX_VERTEX_UNORM8=1,
    MINE_GFX_VERTEX_ENCODING_MASK=0xff,
    MINE_GFX_VERTEX_BINDING_SHIFT=8,
    MINE_GFX_VERTEX_BINDING_MASK=31,
    MINE_GFX_VERTEX_PER_INSTANCE=1u<<13,
    MINE_GFX_VERTEX_STRIDE_SHIFT=16,
};
typedef struct mine_gfx_pipeline_options {
    uint32_t struct_size, vertex_stride, attribute_count, depth_test;
    uint32_t depth_write, reserved[3]; /* triangle list, LESS depth; flags are bool */
} mine_gfx_pipeline_options;
enum {
    MINE_GFX_DEPTH32_FLOAT = 252,
    MINE_GFX_DEPTH24_STENCIL8 = 255,
    MINE_GFX_DEPTH32_STENCIL8 = 260,
    MINE_GFX_DEPTH_FORMAT_SHIFT = 8,
    MINE_GFX_DEPTH_FORMAT_MASK = 0x0fff,
    MINE_GFX_TOPOLOGY_CLASS_SHIFT = 20,
    MINE_GFX_TOPOLOGY_CLASS_MASK = 3,
    MINE_GFX_SAMPLE_COUNT_SHIFT = 24,
};
enum { MINE_GFX_TRIANGLE_STRIP = 1u << 3, MINE_GFX_DRAW_RASTER = 1u << 4,
       MINE_GFX_DYNAMIC_TOPOLOGY = 1u << 5, MINE_GFX_ADAPTIVE_TRIANGLES = MINE_GFX_DYNAMIC_TOPOLOGY,
       MINE_GFX_RENDER_NO_COLOR = 1u << 6,
       MINE_GFX_RASTER_DISCARD = 1u << 7 };
/* Values for the legacy triangle_strip field; 0 retains the pipeline default. */
enum { MINE_GFX_PRIMITIVE_DEFAULT=0,MINE_GFX_PRIMITIVE_TRIANGLE_STRIP=1,
       MINE_GFX_PRIMITIVE_LINE=2,MINE_GFX_PRIMITIVE_LINE_STRIP=3,MINE_GFX_PRIMITIVE_TRIANGLE=4,
       MINE_GFX_PRIMITIVE_POINT=5 };
enum { MINE_GFX_TOPOLOGY_UNSPECIFIED=0,MINE_GFX_TOPOLOGY_POINT=1,
       MINE_GFX_TOPOLOGY_LINE=2,MINE_GFX_TOPOLOGY_TRIANGLE=3 };
typedef struct mine_gfx_buffer_binding {
    uint32_t stage, binding;
    mine_gfx_buffer *buffer;
    uint64_t offset, size;
} mine_gfx_buffer_binding;
typedef struct mine_gfx_sampler mine_gfx_sampler;
typedef struct mine_gfx_sampler_options {
    uint32_t min_filter, mag_filter, address_s, address_t, address_r;
} mine_gfx_sampler_options;
/* Normalized coordinates and one mip. Address modes follow Metal values
 * 0=edge, 2=repeat, 3=mirror repeat, 4=transparent zero. */
int mine_gfx_sampler_create(mine_gfx_device *,const mine_gfx_sampler_options *,mine_gfx_sampler **,char *,size_t);
/* Mip filtering uses Metal values 0=disabled, 1=nearest, 2=linear. */
int mine_gfx_sampler_create_filtered(mine_gfx_device *,const mine_gfx_sampler_options *,
    uint32_t mip_filter,uint32_t max_anisotropy,mine_gfx_sampler **,char *,size_t);
void mine_gfx_sampler_destroy(mine_gfx_sampler *);
/* Zero retains fragment-stage binding for existing callers. */
enum { MINE_GFX_RENDER_VERTEX_RESOURCE = 1 };
typedef struct mine_gfx_render_texture {
    uint32_t index,reserved;
    mine_gfx_target *target;
} mine_gfx_render_texture;
typedef struct mine_gfx_render_sampler {
    uint32_t index,reserved;
    mine_gfx_sampler *sampler;
} mine_gfx_render_sampler;
typedef struct mine_gfx_pass_options {
    uint32_t struct_size, flags;
    float clear_color[4], clear_depth;
    uint32_t reserved;
} mine_gfx_pass_options;
typedef struct mine_gfx_depth_pass {
    uint32_t depth_load, depth_store, stencil_load, stencil_store, clear_stencil;
} mine_gfx_depth_pass;
/* AIR and source compute use the same graphics device, queue, resource registry and
 * pending fence/reaper ownership. Only explicit buffer/image blits transfer data. */
typedef struct mine_gfx_compute_limits {uint32_t max_threads,local[3],groups[3],execution_width;} mine_gfx_compute_limits;
typedef struct mine_gfx_threadgroup_limits {
    uint32_t memory_bytes;
    uint32_t local[3];
} mine_gfx_threadgroup_limits;
typedef struct mine_gfx_compute_buffer {uint32_t binding,reserved;mine_gfx_buffer *buffer;uint64_t offset,size;} mine_gfx_compute_buffer;
typedef struct mine_gfx_compute_image {uint32_t binding,access;mine_gfx_target *image;} mine_gfx_compute_image;
int mine_gfx_compute_device_limits(mine_gfx_device *,mine_gfx_compute_limits *,char *,size_t);
int mine_gfx_compute_threadgroup_limits(mine_gfx_device *,mine_gfx_threadgroup_limits *);
int mine_gfx_compute_supports_formatless_image_writes(const mine_gfx_device *);
int mine_gfx_compute_pipeline_create(mine_gfx_device *,const mine_air_module *,mine_gfx_compute_pipeline **,char *,size_t);
int mine_gfx_compute_pipeline_create_with_archive(mine_gfx_device *,const mine_air_module *,
    const mine_gfx_archive_use *,mine_gfx_compute_pipeline **,char *,size_t);
/* Validated source SPIR-V uses LocalSize {1,1,1} and the 12-byte dispatch guard. */
int mine_gfx_compute_source_pipeline_create(mine_gfx_device *,const uint32_t *words,size_t bytes,
    const char *entry,const struct mine_air_resource *,size_t resource_count,uint32_t requirements,
    const uint32_t local[3],mine_gfx_compute_pipeline **,char *,size_t);
int mine_gfx_compute_source_pipeline_create_with_archive(mine_gfx_device *,const uint32_t *words,size_t bytes,
    const char *entry,const struct mine_air_resource *,size_t resource_count,uint32_t requirements,
    const uint32_t local[3],const mine_gfx_archive_use *,mine_gfx_compute_pipeline **,char *,size_t);
void mine_gfx_compute_pipeline_destroy(mine_gfx_compute_pipeline *);
uint64_t mine_gfx_buffer_size(const mine_gfx_buffer *);
int mine_gfx_compute_command_create(mine_gfx_device *,mine_gfx_command **,char *,size_t);
int mine_gfx_compute_encoder_begin(mine_gfx_command *,int *reuse,char *,size_t);
int mine_gfx_compute_dispatch(mine_gfx_command *,mine_gfx_compute_pipeline *,const mine_gfx_compute_buffer *,size_t,const mine_gfx_compute_image *,size_t,const uint32_t grid[3],char *,size_t);
int mine_gfx_compute_indirect_pipeline_create(mine_gfx_device *,const mine_air_module *,
    mine_gfx_compute_pipeline **,char *,size_t);
int mine_gfx_compute_dispatch_indirect(mine_gfx_command *,mine_gfx_compute_pipeline *,
    const mine_gfx_compute_buffer *,size_t,const mine_gfx_compute_image *,size_t,
    const mine_gfx_buffer *arguments,uint64_t argument_offset,char *,size_t);
int mine_gfx_compute_barrier(mine_gfx_command *,char *,size_t);
int mine_gfx_compute_icb_range(mine_gfx_command *,const mine_gfx_buffer *range,
    uint64_t offset,uint32_t command_capacity,uint64_t *selection,char *,size_t);
int mine_gfx_compute_dispatch_masked(mine_gfx_command *,mine_gfx_compute_pipeline *const *,size_t,
    const mine_gfx_compute_buffer *,size_t,const mine_gfx_compute_image *,size_t,
    const uint32_t grid[3],const uint32_t local[3],int exact,uint64_t selection,uint32_t slot,char *,size_t);
/* Variants follow the nonempty full/tail boxes in ascending XYZ tail-mask order.
 * All boxes are validated and retained together before recording the dispatch. */
int mine_gfx_compute_dispatch_regions(mine_gfx_command *,mine_gfx_compute_pipeline *const *variants,size_t variant_count,
    const mine_gfx_compute_buffer *,size_t,const mine_gfx_compute_image *,size_t,
    const uint32_t grid[3],const uint32_t requested_local[3],char *,size_t);
int mine_gfx_compute_copy_buffer(mine_gfx_command *,mine_gfx_buffer *,mine_gfx_buffer *,
    uint64_t source_offset,uint64_t destination_offset,uint64_t size,char *,size_t);
int mine_gfx_compute_copy_image(mine_gfx_command *,mine_gfx_buffer *,mine_gfx_target *,uint32_t to_image,uint32_t x,uint32_t y,uint32_t width,uint32_t height,uint64_t offset,uint64_t bytes_per_row,uint64_t bytes_per_image,char *,size_t);
typedef struct mine_gfx_subresource {uint32_t x,y,level,slice;} mine_gfx_subresource;
int mine_gfx_compute_copy_image_region(mine_gfx_command *,mine_gfx_buffer *,mine_gfx_target *,
    uint32_t to_image,mine_gfx_subresource,uint32_t width,uint32_t height,uint64_t offset,
    uint64_t bytes_per_row,uint64_t bytes_per_image,char *,size_t);
int mine_gfx_compute_copy_texture(mine_gfx_command *,mine_gfx_target *,mine_gfx_target *,uint32_t source_x,uint32_t source_y,
    uint32_t destination_x,uint32_t destination_y,uint32_t width,uint32_t height,char *,size_t);
int mine_gfx_compute_copy_texture_region(mine_gfx_command *,mine_gfx_target *,mine_gfx_target *,
    mine_gfx_subresource source,mine_gfx_subresource destination,uint32_t width,uint32_t height,char *,size_t);
int mine_gfx_compute_mipmaps(mine_gfx_command *,mine_gfx_target *,char *,size_t);
/* Independent backend: none of these handles may be mixed with mine_vk handles.
 * vendor=0 selects hardware; nonzero is a requirement, not a preference.
 * Render passes currently attach level and layer zero.
 * Only explicit finish/readback calls wait for GPU completion. Device/command
 * destruction is nonblocking wrt GPU; internal completion polling retires held
 * resources after their fence. No app/guest callbacks run on the polling thread. */
#include "mine_gfx_adapter.h"
/* Sets count to the number available and fills the first capacity entries. */
int mine_gfx_device_list(uint32_t vendor, mine_gfx_adapter *, size_t capacity, size_t *count, char *, size_t);
typedef struct mine_gfx_pci_info {
    uint64_t registry_id, dedicated_bytes;
    char model[256];
} mine_gfx_pci_info;
int mine_gfx_pci_device(uint32_t domain, uint32_t bus, uint32_t slot, uint32_t function, mine_gfx_pci_info *);
int mine_gfx_device_create_adapter(const uint8_t uuid[16], uint32_t flags, mine_gfx_device **, char *, size_t);
int mine_gfx_device_create(uint32_t vendor, uint32_t flags, mine_gfx_device **, char *, size_t);
void mine_gfx_device_destroy(mine_gfx_device *);
mine_gfx_info mine_gfx_device_info(const mine_gfx_device *);
int mine_gfx_device_capabilities(const mine_gfx_device *, mine_gfx_capabilities *);
int mine_gfx_device_sample_timestamps(const mine_gfx_device *, uint64_t *cpu_ns, uint64_t *gpu_ns);
/* Bytes of owned Vulkan resource memory retained by this device. */
uint64_t mine_gfx_device_allocated_size(const mine_gfx_device *);
mine_gfx_stats mine_gfx_device_stats(mine_gfx_device *);
/* Distinct native ABI: old statistics layout stays unchanged. */
typedef struct mine_gfx_interop_stats {
    uint64_t exports, consumer_releases, cpu_readbacks, cpu_readback_bytes;
} mine_gfx_interop_stats;
mine_gfx_interop_stats mine_gfx_device_interop_stats(mine_gfx_device *);
int mine_gfx_buffer_create(mine_gfx_device *, uint64_t bytes, uint32_t usage, mine_gfx_buffer **,
                           char *, size_t);
typedef struct {
    mine_gfx_buffer *buffer;
    uint64_t offset, size;
} mine_gfx_inline_slice;
/* The command owns the returned buffer handle. Encoded operations retain its storage. */
int mine_gfx_command_upload_inline(mine_gfx_command *, const void *, size_t, uint32_t usage,
    int indexed_vertex_input, mine_gfx_inline_slice *, char *, size_t);
void *mine_gfx_buffer_contents(mine_gfx_buffer *);
/* Mapped span may be shared by several placement buffers. */
void *mine_gfx_buffer_mapping(mine_gfx_buffer *, void **base, uint64_t *length);
void mine_gfx_buffer_destroy(mine_gfx_buffer *);
enum { MINE_GFX_HEAP_PRIVATE=1, MINE_GFX_HEAP_WRITE_COMBINED=2, MINE_GFX_HEAP_PLACEMENT=4 };
typedef struct { uint64_t size, alignment; } mine_gfx_heap_size;
typedef struct { uint64_t used, allocated, available; } mine_gfx_heap_stats;
typedef struct {
    uint32_t width, height, format, levels, layers, shape, usage, samples;
} mine_gfx_heap_texture;
int mine_gfx_heap_create(mine_gfx_device *, uint64_t size, uint32_t flags, mine_gfx_heap **, char *, size_t);
void mine_gfx_heap_destroy(mine_gfx_heap *);
int mine_gfx_heap_get_stats(mine_gfx_heap *, uint64_t alignment, mine_gfx_heap_stats *, char *, size_t);
int mine_gfx_heap_buffer_size(mine_gfx_device *, uint64_t length, uint32_t usage, mine_gfx_heap_size *, char *, size_t);
int mine_gfx_heap_texture_size(mine_gfx_device *, const mine_gfx_heap_texture *, mine_gfx_heap_size *, char *, size_t);
/* UINT64_MAX selects automatic allocation. Other offsets address a placement heap. */
int mine_gfx_heap_buffer_create(mine_gfx_heap *, uint64_t length, uint32_t usage, uint64_t *offset,
                                mine_gfx_heap_size *, mine_gfx_buffer **, char *, size_t);
int mine_gfx_heap_texture_create(mine_gfx_heap *, const mine_gfx_heap_texture *, uint64_t *offset,
                                 mine_gfx_heap_size *, mine_gfx_target **, char *, size_t);
int mine_gfx_heap_buffer_alias(mine_gfx_buffer *, int make_aliasable);
int mine_gfx_heap_texture_alias(mine_gfx_target *, int make_aliasable);
int mine_gfx_target_create(mine_gfx_device *, uint32_t width, uint32_t height, mine_gfx_target **,
                           char *, size_t);
int mine_gfx_target_create_format(mine_gfx_device *,uint32_t,uint32_t,uint32_t,mine_gfx_target **,char *,size_t);
/* The consumer lists 2D-sampleable modifiers for its actual EGL render node.
 * The producer can use its native layout when both render nodes match. */
int mine_gfx_target_create_for_display(mine_gfx_device *,uint32_t width,uint32_t height,uint32_t format,
    uint32_t render_major,uint32_t render_minor,const uint64_t *modifiers,size_t modifier_count,
    mine_gfx_target **,char *,size_t);
int mine_gfx_depth_format_supported(const mine_gfx_device *, uint32_t format);
int mine_gfx_sample_count_supported(const mine_gfx_device *, uint32_t samples);
int mine_gfx_depth_target_create(mine_gfx_device *,uint32_t,uint32_t,uint32_t,mine_gfx_target **,char *,size_t);
int mine_gfx_multisample_target_create(mine_gfx_device *,uint32_t,uint32_t,uint32_t,uint32_t,mine_gfx_target **,char *,size_t);
int mine_gfx_sampled_texture_create(mine_gfx_device *,uint32_t,uint32_t,uint32_t,mine_gfx_target **,char *,size_t);
enum { MINE_GFX_VIEW_2D=0, MINE_GFX_VIEW_2D_ARRAY=1, MINE_GFX_VIEW_CUBE=2 };
enum { MINE_GFX_TEXTURE_RENDER_TARGET=1, MINE_GFX_TEXTURE_SHADER_WRITE=2 };
int mine_gfx_mip_texture_create(mine_gfx_device *,uint32_t width,uint32_t height,uint32_t format,
    uint32_t levels,uint32_t layers,uint32_t array_texture,uint32_t usage,mine_gfx_target **,char *,size_t);
int mine_gfx_target_upload(mine_gfx_target *,const void *bytes,size_t row,size_t length,char *,size_t);
void mine_gfx_target_destroy(mine_gfx_target *);
int mine_gfx_pipeline_create(mine_gfx_device *, const mine_msl_module *vertex,
                             const mine_msl_module *fragment, const mine_gfx_pipeline_options *,
                             const mine_gfx_vertex_attribute *, mine_gfx_pipeline **, char *,
                             size_t);
int mine_gfx_pipeline_create_with_archive(mine_gfx_device *,const mine_msl_module *,const mine_msl_module *,
    const mine_gfx_pipeline_options *,const mine_gfx_vertex_attribute *,const mine_gfx_archive_use *,
    mine_gfx_pipeline **,char *,size_t);
/* reserved[1] of the existing pipeline options is MINE_GFX_BLEND_ADDITIVE. */
enum { MINE_GFX_BLEND_ADDITIVE=1 };
/* Encodes explicit Metal blend factors/operations and RGBA write mask. */
enum { MINE_GFX_BLEND_CONFIGURED=1u<<31, MINE_GFX_BLEND_ENABLED=1u<<30 };
/* reserved[2] selects culling for fixed-stage GL callers. */
enum { MINE_GFX_CULL_FRONT=1,MINE_GFX_CULL_BACK=2,MINE_GFX_FRONT_CLOCKWISE=4 };
int mine_gfx_pipeline_create_air(mine_gfx_device *,const mine_air_render_pair *,
                                 const mine_gfx_pipeline_options *,mine_gfx_pipeline **,char *,size_t);
int mine_gfx_pipeline_create_air_attributes(mine_gfx_device *,const mine_air_render_pair *,
    const mine_gfx_pipeline_options *,const mine_gfx_vertex_attribute *,mine_gfx_pipeline **,char *,size_t);
int mine_gfx_pipeline_create_air_with_archive(mine_gfx_device *,const mine_air_render_pair *,
    const mine_gfx_pipeline_options *,const mine_gfx_vertex_attribute *,const mine_gfx_archive_use *,
    mine_gfx_pipeline **,char *,size_t);
/* Native compiler output with verified SPIR-V and matching input/resource reflection. */
int mine_gfx_pipeline_create_stages(mine_gfx_device *,const mine_air_render_stage *vertex,
    const mine_air_render_stage *fragment,const mine_gfx_pipeline_options *,
    const mine_gfx_vertex_attribute *,mine_gfx_pipeline **,char *,size_t);
uint32_t mine_gfx_pipeline_shader_vertex_streams(const mine_gfx_pipeline *);
void mine_gfx_pipeline_destroy(mine_gfx_pipeline *);
int mine_gfx_group_create(mine_gfx_pipeline *, const mine_gfx_buffer_binding *, size_t count,
                          mine_gfx_group **, char *, size_t);
int mine_gfx_group_create_render(mine_gfx_pipeline *,const mine_gfx_buffer_binding *,size_t,
    const mine_gfx_render_texture *,size_t,const mine_gfx_render_sampler *,size_t,
    mine_gfx_group **,char *,size_t);
void mine_gfx_group_destroy(mine_gfx_group *);
int mine_gfx_command_create(mine_gfx_device *, mine_gfx_target *, const mine_gfx_pass_options *,
                            mine_gfx_command **, char *, size_t);
int mine_gfx_command_create_with_depth(mine_gfx_device *, mine_gfx_target *, mine_gfx_target *,
    const mine_gfx_pass_options *, const mine_gfx_depth_pass *, mine_gfx_command **, char *, size_t);
int mine_gfx_command_create_render(mine_gfx_device *, mine_gfx_target *, mine_gfx_target *, uint32_t width,
    uint32_t height,const mine_gfx_pass_options *,const mine_gfx_depth_pass *,mine_gfx_command **,char *,size_t);
int mine_gfx_command_create_render_resolve(mine_gfx_device *,mine_gfx_target *color,mine_gfx_target *depth,
    mine_gfx_target *resolve,uint32_t width,uint32_t height,const mine_gfx_pass_options *,
    const mine_gfx_depth_pass *,mine_gfx_command **,char *,size_t);
/* Pass-wide viewport in top-left framebuffer coordinates, set before recording draws. */
typedef struct mine_gfx_viewport { float x,y,width,height,min_depth,max_depth; } mine_gfx_viewport;
typedef struct mine_gfx_render_state {
    mine_gfx_viewport viewport;
    uint32_t scissor[4];
    uint32_t has_scissor,cull_mode,clockwise,depth_compare,depth_write,triangle_strip; /* MINE_GFX_PRIMITIVE_* */
    uint32_t depth_clip_mode,triangle_fill_mode;
    float depth_bias,depth_bias_slope,depth_bias_clamp,blend_color[4];
} mine_gfx_render_state;
int mine_gfx_command_viewport(mine_gfx_command *,const mine_gfx_viewport *,char *,size_t);
int mine_gfx_command_draw(mine_gfx_command *, mine_gfx_group *, mine_gfx_buffer *vertices,
                          uint64_t vertex_offset, uint32_t first_vertex, uint32_t vertex_count,
                          char *, size_t);
int mine_gfx_command_draw_state(mine_gfx_command *,mine_gfx_group *,mine_gfx_buffer *vertices,uint64_t vertex_offset,
    mine_gfx_buffer *indices,uint64_t index_offset,uint32_t index_type,uint32_t first,uint32_t count,
    uint32_t instances,int32_t base_vertex,uint32_t first_instance,const mine_gfx_render_state *,char *,size_t);
typedef struct mine_gfx_vertex_buffer_binding {
    uint32_t binding;
    mine_gfx_buffer *buffer;
    uint64_t offset;
} mine_gfx_vertex_buffer_binding;
int mine_gfx_command_draw_streams(mine_gfx_command *,mine_gfx_group *,mine_gfx_buffer *vertices,uint64_t vertex_offset,
    const mine_gfx_vertex_buffer_binding *,size_t stream_count,mine_gfx_buffer *indices,uint64_t index_offset,
    uint32_t index_type,uint32_t first,uint32_t count,uint32_t instances,int32_t base_vertex,uint32_t first_instance,
    const mine_gfx_render_state *,char *,size_t);
/* A zero stream size uses the rest of that buffer. */
int mine_gfx_command_draw_streams_with_ranges(mine_gfx_command *,mine_gfx_group *,
    mine_gfx_buffer *vertices,uint64_t vertex_offset,const mine_gfx_vertex_buffer_binding *,
    const uint64_t *stream_sizes,size_t stream_count,mine_gfx_buffer *indices,uint64_t index_offset,
    uint32_t index_type,uint32_t first,uint32_t count,uint32_t instances,int32_t base_vertex,uint32_t first_instance,
    const mine_gfx_render_state *,char *,size_t);
int mine_gfx_command_draw_indirect(mine_gfx_command *,mine_gfx_group *,mine_gfx_buffer *vertices,
                                   uint64_t vertex_offset,mine_gfx_buffer *arguments,uint64_t arguments_offset,
                                   char *,size_t);
/* An idle queue can complete an empty submission without allocating a fence. */
int mine_gfx_queue_marker(mine_gfx_device *, uint64_t logical_queue, mine_gfx_command **, char *, size_t);
int mine_gfx_event_create(mine_gfx_device *, mine_gfx_event **, char *, size_t);
enum {
    MINE_GFX_FENCE_VERTEX=1, MINE_GFX_FENCE_FRAGMENT=2,
    MINE_GFX_FENCE_COMPUTE=4, MINE_GFX_FENCE_BLIT=8
};
int mine_gfx_pass_fence_create(mine_gfx_device *, mine_gfx_pass_fence **, char *, size_t);
void mine_gfx_pass_fence_destroy(mine_gfx_pass_fence *);
int mine_gfx_pass_fence_encode(mine_gfx_command *, mine_gfx_pass_fence *, uint32_t stages,
                               int update, char *, size_t);
typedef struct mine_gfx_event_handle mine_gfx_event_handle;
enum { MINE_GFX_EVENT_TOKEN_SIZE = 40 };
int mine_gfx_shared_event_create(mine_gfx_device *, mine_gfx_event **, char *, size_t);
int mine_gfx_event_handle_create(mine_gfx_event *, mine_gfx_event_handle **, char *, size_t);
int mine_gfx_event_handle_encode(mine_gfx_event_handle *, void *, size_t, char *, size_t);
int mine_gfx_event_handle_decode(const void *, size_t, mine_gfx_event_handle **, char *, size_t);
int mine_gfx_event_handle_open(mine_gfx_device *, mine_gfx_event_handle *, mine_gfx_event **,
                               char *, size_t);
void mine_gfx_event_handle_destroy(mine_gfx_event_handle *);
void mine_gfx_event_destroy(mine_gfx_event *);
int mine_gfx_event_get_value(mine_gfx_event *, uint64_t *value, char *, size_t);
int mine_gfx_event_set_value(mine_gfx_event *, uint64_t value, char *, size_t);
int mine_gfx_event_wait_value(mine_gfx_event *, uint64_t value, uint64_t timeout_ns,
                              uint64_t *signaled_value, char *, size_t);
/* Make a wait or signal leaf for the command sequence at its current boundary. */
int mine_gfx_event_command(mine_gfx_event *, uint64_t value, int signal,
                           mine_gfx_command **, char *, size_t);
int mine_gfx_command_commit(mine_gfx_command *, char *, size_t);
/* A committed sequence may be deferred behind an event on this logical queue.
 * scheduled becomes 1 once every leaf of this sequence has reached Vulkan. */
int mine_gfx_command_commit_ordered(mine_gfx_command *, uint64_t logical_queue, int *scheduled,
                                    char *, size_t);
int mine_gfx_command_wait_scheduled(mine_gfx_command *, uint64_t timeout_ns, char *, size_t);
/* After an explicit scheduling deadline, drop this still-deferred sequence.
 * Returns TIMEOUT if dropped, or OK if the scheduler has already submitted it. */
int mine_gfx_command_expire_deferred(mine_gfx_command *, char *, size_t);
/* Returns a retained view only while this sequence is the target's latest producer. */
int mine_gfx_command_output_clone_current(mine_gfx_command *, mine_gfx_target *,
                                          mine_gfx_command **, char *, size_t);
int mine_gfx_command_finish(mine_gfx_command *, uint64_t timeout_ns, char *, size_t);
int mine_gfx_command_readback(mine_gfx_command *, void *rgba, size_t bytes, uint64_t timeout_ns,
                              char *, size_t);
typedef struct mine_gfx_host_memory mine_gfx_host_memory;
/* Page-aligned CPU storage. An in-flight readback retains the allocation
 * until its fence retires. After TIMEOUT, wait before accessing the pages. */
int mine_gfx_host_memory_create(size_t bytes,mine_gfx_host_memory **,void **address,
                                size_t *allocation);
int mine_gfx_host_memory_wait(mine_gfx_host_memory *,uint64_t timeout_ns);
void mine_gfx_host_memory_destroy(mine_gfx_host_memory *);
int mine_gfx_command_readback_host(mine_gfx_command *,mine_gfx_host_memory *,size_t row_bytes,
                                   uint64_t timeout_ns,char *,size_t);
int mine_gfx_command_state(const mine_gfx_command *);
mine_gfx_timing mine_gfx_command_timing(const mine_gfx_command *);
void mine_gfx_command_destroy(mine_gfx_command *);
/* Native-only Linux interop ABI. A successful export owns one consumer lease;
 * fds[plane]/sync_fd are newly owned by the caller. sync_fd==-1 means already signaled.
 * release transfers ownership of consumer_sync_fd only on success; it schedules
 * the next producer's GPU wait and retains the allocation until sampling ends.
 * This ABI is never passed as Darwin file descriptors to guest code. */
enum { MINE_GFX_DMABUF_SHARED_SYSTEM_MEMORY=1 };
typedef struct mine_gfx_dmabuf {
    uint32_t struct_size, width, height, fourcc, plane_count, reserved;
    uint64_t modifier;
    int32_t fds[4], sync_fd;
    uint32_t flags; /* MINE_GFX_DMABUF_* placement flags */
    uint32_t offsets[4], strides[4];
    /* Allocation identity within the producer process, across logical devices.
     * Repeated exports duplicate the same underlying dma-buf. */
    uint64_t allocation_key;
} mine_gfx_dmabuf;
/* An actual allocation query, not a requested environment policy. DRM identity
 * identifies the source. Consumers must validate the DMA-BUF layout and synchronization. */
typedef struct mine_gfx_interop_info {
    uint32_t struct_size,external,render_major,render_minor;
} mine_gfx_interop_info;
/* The next producer still waits for all retired external consumer fences. */
int mine_gfx_target_write_available(const mine_gfx_target *);
int mine_gfx_target_external_modifier(const mine_gfx_target *,uint64_t *modifier,char *,size_t);
int mine_gfx_target_interop_info(const mine_gfx_target *,mine_gfx_interop_info *,char *,size_t);
/* Retain an exportable producer view for a different physical device. */
/* A focused visible peer consumes this frame. Its discrete producer may stay ready
 * across short repaint intervals to avoid waking a suspended GPU on first input. */
int mine_gfx_command_for_interactive_peer_display(mine_gfx_command *,int focused,mine_gfx_command **,char *,size_t);
/* A notification token owns only the worker's signal. It never holds the device
 * alive. Requesting a wake only notifies the worker, even during runtime resume. */
mine_gfx_peer_wake *mine_gfx_peer_wake_create(mine_gfx_device *);
void mine_gfx_peer_wake_request(mine_gfx_peer_wake *);
void mine_gfx_peer_wake_destroy(mine_gfx_peer_wake *);
int mine_gfx_command_for_peer_display(mine_gfx_command *,mine_gfx_command **,char *,size_t);
int mine_gfx_command_export_dmabuf(mine_gfx_command *, mine_gfx_dmabuf *, char *, size_t);
int mine_gfx_command_release_dmabuf(mine_gfx_command *, int consumer_sync_fd, char *, size_t);
/* Writable leases also wait for earlier external readers. A completed write
 * publishes its fence as the new image contents for subsequent imports. */
int mine_gfx_command_export_dmabuf_write(mine_gfx_command *, mine_gfx_dmabuf *, char *, size_t);
int mine_gfx_command_release_dmabuf_write(mine_gfx_command *, int consumer_sync_fd, char *, size_t);
uint64_t mine_gfx_command_external_version(mine_gfx_command *);
/* Private regression observability: device/buffer/target/code/group/command live
 * counts. This performs no waiting and returns only process-local counters. */
void mine_gfx_live_objects(uint64_t counts[6]);
int mine_gfx_half_image_create(mine_gfx_device *,uint32_t,uint32_t,mine_gfx_target **,char *,size_t);
/* Append an encoding same-device leaf, retaining ordered ownership. No submission/wait here. */
int mine_gfx_command_chain_append(mine_gfx_command *,mine_gfx_command *,char *,size_t);
int mine_gfx_command_output_clone(mine_gfx_command *,mine_gfx_target *,mine_gfx_command **,char *,size_t);
#ifdef __cplusplus
}
static_assert(sizeof(mine_gfx_pipeline_options) == 32);
static_assert(sizeof(mine_gfx_vertex_attribute) == 16);
static_assert(sizeof(mine_gfx_buffer_binding) == 32);
static_assert(sizeof(mine_gfx_pass_options) == 32);
static_assert(sizeof(mine_gfx_timing) == 24);
static_assert(offsetof(mine_gfx_buffer_binding, buffer) == 8);
static_assert(offsetof(mine_gfx_buffer_binding, offset) == 16);
#endif
#endif
