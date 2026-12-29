// Which flag bytes does an Adreno put beside a compressed texture (UBWC)? Runs under Android on the tablet's own Vulkan driver, writes nothing but its lines.
//   ubwc_probe               looks only: what is in the flag plane of a fresh texture, after a clear and after noise (a block that stays uncompressed)
//   ubwc_probe try 1f [FMT]  fills a texture's flag plane with 0x1f and its pixels with bytes 0x40, has the GPU read it, draws a small square into it and
//                            reads again. Right: every pixel has the one value. A wrong byte can hang the GPU; Android then restarts the GPU for us alone.
// Our Metal driver fills the flag plane of every new texture that way (metal-plan ADRENO740_UBWC_UNCOMPRESSED_BYTE).
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

enum { SIDE = 256, PLANE = 4096 };
static const uint32_t kVert[] =
#include "full.vert.inc"
;
static const uint32_t kFrag[] =
#include "noise.frag.inc"
;
static const uint32_t kRead[] =
#include "read.comp.inc"
;
static const struct { const char *name; VkFormat format; uint32_t cpp; double fill; } kFormats[] = {
    {"rgba8", VK_FORMAT_R8G8B8A8_UNORM, 4, 64 / 255.0},
    {"rgb10a2", VK_FORMAT_A2B10G10R10_UNORM_PACK32, 4, -1},
    {"rg11b10f", VK_FORMAT_B10G11R11_UFLOAT_PACK32, 4, -1},
    {"rgba16f", VK_FORMAT_R16G16B16A16_SFLOAT, 8, 2.125},
    {"rgba32f", VK_FORMAT_R32G32B32A32_SFLOAT, 16, 3.00392150878906},
    {"rg16f", VK_FORMAT_R16G16_SFLOAT, 4, 2.125},
    {"r32f", VK_FORMAT_R32_SFLOAT, 4, 3.00392150878906},
    {"r16f", VK_FORMAT_R16_SFLOAT, 2, 2.125},
    {"rg8", VK_FORMAT_R8G8_UNORM, 2, 64 / 255.0},
    {"r8", VK_FORMAT_R8_UNORM, 1, 64 / 255.0},
};
static VkPhysicalDevice gPhysical;
static VkDevice gDevice;
static VkQueue gQueue;
static VkCommandPool gPool;
static VkPhysicalDeviceMemoryProperties gMemory;

static void must(VkResult r, const char *what)
{
    if (r == VK_SUCCESS) return;
    printf("  -> %s: %s (%d)\n", what, r == VK_ERROR_DEVICE_LOST ? "THE GPU WAS RESTARTED" : r == VK_TIMEOUT ? "NOT FINISHED AFTER 5 S" : "failed", r);
    fflush(stdout);
    _Exit(r == VK_ERROR_DEVICE_LOST || r == VK_TIMEOUT ? 2 : 1);
}
// at: where the processor sees it; null: it need not.
static VkDeviceMemory memory(VkMemoryRequirements need, void **at)
{
    const VkMemoryPropertyFlags wanted = at ? VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT : 0;
    for (uint32_t i = 0; i < gMemory.memoryTypeCount; ++i) {
        if (!(need.memoryTypeBits >> i & 1) || (gMemory.memoryTypes[i].propertyFlags & wanted) != wanted) continue;
        VkDeviceMemory m;
        must(vkAllocateMemory(gDevice, &(VkMemoryAllocateInfo){VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = need.size, .memoryTypeIndex = i}, 0, &m), "memory");
        if (at) must(vkMapMemory(gDevice, m, 0, VK_WHOLE_SIZE, 0, at), "map");
        return m;
    }
    must(VK_ERROR_FEATURE_NOT_PRESENT, "memory of that kind");
    return VK_NULL_HANDLE;
}
static VkBuffer buffer(VkDeviceSize bytes, VkMemoryRequirements *need)
{
    VkBuffer b;
    must(vkCreateBuffer(gDevice, &(VkBufferCreateInfo){VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = bytes,
        .usage = VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT}, 0, &b), "buffer");
    vkGetBufferMemoryRequirements(gDevice, b, need);
    return b;
}
static VkCommandBuffer begin(void)
{
    VkCommandBuffer c;
    must(vkAllocateCommandBuffers(gDevice, &(VkCommandBufferAllocateInfo){VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = gPool, .commandBufferCount = 1}, &c), "commands");
    must(vkBeginCommandBuffer(c, &(VkCommandBufferBeginInfo){VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}), "begin");
    return c;
}
static void run(VkCommandBuffer c, const char *what)
{
    VkFence f;
    must(vkEndCommandBuffer(c), "end");
    must(vkCreateFence(gDevice, &(VkFenceCreateInfo){VK_STRUCTURE_TYPE_FENCE_CREATE_INFO}, 0, &f), "fence");
    must(vkQueueSubmit(gQueue, 1, &(VkSubmitInfo){VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &c}, f), what);
    must(vkWaitForFences(gDevice, 1, &f, 1, 5000000000ull), what);
    vkDestroyFence(gDevice, f, 0);
    vkFreeCommandBuffers(gDevice, gPool, 1, &c);
}
// Everything before is finished and visible to everybody, the processor included.
static void barrier(VkCommandBuffer c, VkImage image, VkImageLayout from, VkImageLayout to)
{
    vkCmdPipelineBarrier(c, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_HOST_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_HOST_BIT, 0,
        1, &(VkMemoryBarrier){VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_READ_BIT}, 0, 0,
        1, &(VkImageMemoryBarrier){VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_READ_BIT, .oldLayout = from, .newLayout = to,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .image = image, .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}});
}
// The driver keeps the processor out of a compressed texture's memory. A buffer over the same memory gets at the bytes as they are: the GPU copies them.
static void copy(VkImage image, VkImageLayout is, VkBuffer from, VkBuffer to, VkDeviceSize bytes)
{
    VkCommandBuffer c = begin();
    if (is != VK_IMAGE_LAYOUT_UNDEFINED) barrier(c, image, is, is);
    vkCmdCopyBuffer(c, from, to, 1, &(VkBufferCopy){0, 0, bytes});
    vkCmdPipelineBarrier(c, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT | VK_PIPELINE_STAGE_HOST_BIT, 0,
        1, &(VkMemoryBarrier){VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_HOST_READ_BIT}, 0, 0, 0, 0);
    if (is != VK_IMAGE_LAYOUT_UNDEFINED) barrier(c, image, is, is);
    run(c, "a copy of the raw bytes");
}
static VkShaderModule shader(const uint32_t *words, size_t bytes)
{
    VkShaderModule m;
    must(vkCreateShaderModule(gDevice, &(VkShaderModuleCreateInfo){VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = bytes, .pCode = words}, 0, &m), "shader");
    return m;
}
// The flag plane's bytes. This driver has it behind the pixels (Mesa and we: before them; the GPU is told both addresses).
static void flags(const char *when, const uint8_t *plane)
{
    unsigned count[256] = {0};
    const unsigned all = PLANE;
    for (uint32_t i = 0; i < PLANE; ++i) ++count[plane[i]];
    printf("  %-28s", when);
    for (int shown = 0; shown < 6; ++shown) {
        int most = 0;
        for (int i = 1; i < 256; ++i) if (count[i] > count[most]) most = i;
        if (!count[most]) break;
        printf(" %02x: %u%%", most, (count[most] * 100 + all / 2) / all);
        count[most] = 0;
    }
    printf("\n");
}

static void probe(uint32_t f, int tried)
{
    printf("%s\n", kFormats[f].name);
    fflush(stdout);
    const VkImageUsageFlags usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    VkImage image;
    VkMemoryRequirements need;
    void *mapped;
    if (vkCreateImage(gDevice, &(VkImageCreateInfo){VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D, .format = kFormats[f].format, .extent = {SIDE, SIDE, 1},
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = usage}, 0, &image) != VK_SUCCESS) {
        printf("  -> cannot be drawn into\n");
        return;
    }
    vkGetImageMemoryRequirements(gDevice, image, &need);
    const uint32_t pixels = SIDE * SIDE * kFormats[f].cpp;
    printf("  %llu bytes, %u of them pixels\n", (unsigned long long)need.size, pixels);
    if (need.size < pixels + PLANE) {
        printf("  -> this driver does not compress it\n");
        return;
    }
    VkMemoryRequirements rawNeed, stageNeed;
    const VkBuffer raw = buffer(need.size, &rawNeed), stage = buffer(need.size, &stageNeed);
    need.memoryTypeBits &= rawNeed.memoryTypeBits;
    if (rawNeed.size > need.size) need.size = rawNeed.size;
    const VkDeviceMemory held = memory(need, 0);
    must(vkBindImageMemory(gDevice, image, held, 0), "bind");
    must(vkBindBufferMemory(gDevice, raw, held, 0), "bind");
    must(vkBindBufferMemory(gDevice, stage, memory(stageNeed, &mapped), 0), "bind");
    volatile uint8_t *const at = mapped;
    vkGetImageMemoryRequirements(gDevice, image, &need);
    memset(mapped, 0xa5, need.size);
    copy(image, VK_IMAGE_LAYOUT_UNDEFINED, stage, raw, need.size);
    VkImageView view;
    must(vkCreateImageView(gDevice, &(VkImageViewCreateInfo){VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = kFormats[f].format,
        .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}}, 0, &view), "view");

    // the pipelines: noise into the texture, and the texture into a buffer
    VkPipelineLayout drawLayout, readLayout;
    VkPipeline draw, read;
    VkDescriptorSetLayout setLayout;
    VkSampler sampler;
    must(vkCreatePipelineLayout(gDevice, &(VkPipelineLayoutCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO}, 0, &drawLayout), "layout");
    const VkDynamicState moving[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR};
    const VkPipelineShaderStageCreateInfo stages[] = {
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = shader(kVert, sizeof kVert), .pName = "main"},
        {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = shader(kFrag, sizeof kFrag), .pName = "main"}};
    must(vkCreateGraphicsPipelines(gDevice, 0, 1, &(VkGraphicsPipelineCreateInfo){VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
        .pNext = &(VkPipelineRenderingCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO, .colorAttachmentCount = 1, .pColorAttachmentFormats = &kFormats[f].format},
        .stageCount = 2, .pStages = stages,
        .pVertexInputState = &(VkPipelineVertexInputStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO},
        .pInputAssemblyState = &(VkPipelineInputAssemblyStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST},
        .pViewportState = &(VkPipelineViewportStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1},
        .pRasterizationState = &(VkPipelineRasterizationStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .lineWidth = 1},
        .pMultisampleState = &(VkPipelineMultisampleStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = VK_SAMPLE_COUNT_1_BIT},
        .pColorBlendState = &(VkPipelineColorBlendStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1,
            .pAttachments = &(VkPipelineColorBlendAttachmentState){.colorWriteMask = 15}},
        .pDynamicState = &(VkPipelineDynamicStateCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = 2, .pDynamicStates = moving},
        .layout = drawLayout}, 0, &draw), "draw pipeline");
    must(vkCreateDescriptorSetLayout(gDevice, &(VkDescriptorSetLayoutCreateInfo){VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 2,
        .pBindings = (VkDescriptorSetLayoutBinding[]){{0, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_COMPUTE_BIT, 0},
        {1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT, 0}}}, 0, &setLayout), "set layout");
    must(vkCreatePipelineLayout(gDevice, &(VkPipelineLayoutCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = 1, .pSetLayouts = &setLayout}, 0, &readLayout), "layout");
    must(vkCreateComputePipelines(gDevice, 0, 1, &(VkComputePipelineCreateInfo){VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
        .stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_COMPUTE_BIT, .module = shader(kRead, sizeof kRead), .pName = "main"},
        .layout = readLayout}, 0, &read), "read pipeline");
    must(vkCreateSampler(gDevice, &(VkSamplerCreateInfo){VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO}, 0, &sampler), "sampler");
    VkBuffer out;
    VkMemoryRequirements outNeed;
    void *outAt;
    must(vkCreateBuffer(gDevice, &(VkBufferCreateInfo){VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = SIDE * SIDE * 16, .usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT}, 0, &out), "buffer");
    vkGetBufferMemoryRequirements(gDevice, out, &outNeed);
    must(vkBindBufferMemory(gDevice, out, memory(outNeed, &outAt), 0), "bind");
    VkDescriptorPool sets;
    VkDescriptorSet set;
    must(vkCreateDescriptorPool(gDevice, &(VkDescriptorPoolCreateInfo){VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 2,
        .pPoolSizes = (VkDescriptorPoolSize[]){{VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1}, {VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1}}}, 0, &sets), "pool");
    must(vkAllocateDescriptorSets(gDevice, &(VkDescriptorSetAllocateInfo){VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = sets, .descriptorSetCount = 1, .pSetLayouts = &setLayout}, &set), "set");
    vkUpdateDescriptorSets(gDevice, 2, (VkWriteDescriptorSet[]){
        {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .dstBinding = 0, .descriptorCount = 1, .descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
            .pImageInfo = &(VkDescriptorImageInfo){sampler, view, VK_IMAGE_LAYOUT_GENERAL}},
        {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .dstBinding = 1, .descriptorCount = 1, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
            .pBufferInfo = &(VkDescriptorBufferInfo){out, 0, VK_WHOLE_SIZE}}}, 0, 0);

    // 0: only made ready, 1: cleared, 2: noise everywhere, 3: noise in a square of 40 x 40 at (100, 100), the rest kept
    for (int step = 0; step < 3; ++step) {
        VkCommandBuffer c = begin();
        if (step == 0) barrier(c, image, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL);
        const int kind = tried >= 0 ? (step == 2 ? 3 : 0) : step;
        if (kind) {
            vkCmdBeginRendering(c, &(VkRenderingInfo){VK_STRUCTURE_TYPE_RENDERING_INFO, .renderArea = {{0, 0}, {SIDE, SIDE}}, .layerCount = 1, .colorAttachmentCount = 1,
                .pColorAttachments = &(VkRenderingAttachmentInfo){VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO, .imageView = view, .imageLayout = VK_IMAGE_LAYOUT_GENERAL,
                    .loadOp = kind == 3 ? VK_ATTACHMENT_LOAD_OP_LOAD : VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE,
                    .clearValue.color.float32 = {0.3f, 0.6f, 0.1f, 1}}});
            if (kind >= 2) {
                vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, draw);
                vkCmdSetViewport(c, 0, 1, &(VkViewport){0, 0, SIDE, SIDE, 0, 1});
                vkCmdSetScissor(c, 0, 1, &(VkRect2D){kind == 3 ? (VkOffset2D){100, 100} : (VkOffset2D){0, 0}, kind == 3 ? (VkExtent2D){40, 40} : (VkExtent2D){SIDE, SIDE}});
                vkCmdDraw(c, 3, 1, 0, 0);
            }
            vkCmdEndRendering(c);
        }
        barrier(c, image, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_GENERAL);
        if (tried >= 0 && step) {
            vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_COMPUTE, read);
            vkCmdBindDescriptorSets(c, VK_PIPELINE_BIND_POINT_COMPUTE, readLayout, 0, 1, &set, 0, 0);
            vkCmdDispatch(c, SIDE / 8, SIDE / 8, 1);
            barrier(c, image, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_GENERAL);
        }
        const char *const looked[] = {"a new texture:", "cleared:", "noise:"}, *const used[] = {"a new texture:", "read as it was filled:", "a square drawn, read again:"};
        run(c, tried >= 0 ? used[step] : looked[step]);
        copy(image, VK_IMAGE_LAYOUT_GENERAL, raw, stage, need.size);
        flags(tried >= 0 ? used[step] : looked[step], (const uint8_t *)at + pixels);
        if (tried >= 0 && step) {
            const float *p = outAt;
            const float first = p[0];
            unsigned wrong = 0;
            const double want = kFormats[f].fill >= 0 ? kFormats[f].fill : first;
            for (int i = 0; i < SIDE * SIDE; ++i) {
                const int x = i % SIDE, y = i / SIDE;
                if (step == 2 && x >= 100 && x < 140 && y >= 100 && y < 140) continue;
                wrong += !(fabs(p[4 * i] - want) < 1e-3);
            }
            printf("    red is %g, %s; %u pixels outside the square are different\n", first, wrong ? "WRONG" : "right", wrong);
        }
        if (tried >= 0 && step == 0) {
            memset(mapped, 0x40, pixels);
            memset((uint8_t *)mapped + pixels, tried, need.size - pixels);
            copy(image, VK_IMAGE_LAYOUT_GENERAL, stage, raw, need.size);
            memset(mapped, 0, need.size);
            copy(image, VK_IMAGE_LAYOUT_GENERAL, raw, stage, need.size);
            flags("filled by us:", (const uint8_t *)at + pixels);
        }
        fflush(stdout);
    }
}

int main(int argc, char **argv)
{
    const int tried = argc > 2 && !strcmp(argv[1], "try") ? (int)(strtoul(argv[2], 0, 16) & 0xff) : -1;
    VkInstance instance;
    must(vkCreateInstance(&(VkInstanceCreateInfo){VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo =
        &(VkApplicationInfo){VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_3}}, 0, &instance), "Vulkan");
    uint32_t one = 1;
    if (vkEnumeratePhysicalDevices(instance, &one, &gPhysical) < 0 || !one) return puts("no GPU"), 1;
    VkPhysicalDeviceProperties is;
    vkGetPhysicalDeviceProperties(gPhysical, &is);
    vkGetPhysicalDeviceMemoryProperties(gPhysical, &gMemory);
    printf("%s, id %08x, driver %08x\n", is.deviceName, is.deviceID, is.driverVersion);
    const float priority = 0;
    must(vkCreateDevice(gPhysical, &(VkDeviceCreateInfo){VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = &(VkPhysicalDeviceDynamicRenderingFeatures){VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES, .dynamicRendering = 1}, .queueCreateInfoCount = 1,
        .pQueueCreateInfos = &(VkDeviceQueueCreateInfo){VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueCount = 1, .pQueuePriorities = &priority}}, 0, &gDevice), "device");
    vkGetDeviceQueue(gDevice, 0, 0, &gQueue);
    must(vkCreateCommandPool(gDevice, &(VkCommandPoolCreateInfo){VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO}, 0, &gPool), "command pool");
    for (uint32_t f = 0; f < sizeof kFormats / sizeof kFormats[0]; ++f)
        if (argc < 4 || !strcmp(argv[3], kFormats[f].name)) probe(f, tried);
    puts("done");
    return 0;
}
