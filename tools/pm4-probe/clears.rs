//! One batch per line of the table: a render pass that only clears what it draws to (load: Clear, no draw).
//! Copied to rust/metal-plan/examples by build.sh.   clears TABLE OUT_DIR
//! A line: NAME FORMAT LAYOUT WIDTH HEIGHT STRIDE BYTES ADDRESS COLOUR_STRIDE COLOUR_BYTES
//! A depth or stencil texture with COLOUR_BYTES gets an rgba8 colour texture 64 MiB behind it, cleared in the same pass.
use metal_plan::{CacheOwnershipTracker, CommandPlan, MemoryLimits, RenderPassAttachment, RenderPassDescriptor, ResourceRegistry};
use native_metal_schema::{
    batch_flags, visibility_flags, BackendKind, CoherencyMode, LoadAction, NmGpuAddress, NmResourceDescriptor, NmResourceToken, NmVisibilityContract, RenderMode,
    ResourceKind, StoreAction,
};

fn main() {
    let mut args = std::env::args().skip(1);
    let (table, out) = (args.next().unwrap(), args.next().unwrap());
    let (mut made, mut refused) = (0, 0);
    for line in std::fs::read_to_string(table).unwrap().lines() {
        let f: Vec<&str> = line.split_whitespace().collect();
        let n = |i: usize| f[i].parse::<u64>().unwrap();
        let as_gen = 7u64;
        let mut reg = ResourceRegistry::new(as_gen, MemoryLimits::default());
        let mut cache = CacheOwnershipTracker::default();
        let mut texture = |id: u64, va: u64, size_bytes: u64, layout: u64, format: u64, stride: u64| reg.register_resource(
            NmResourceDescriptor {
                token: NmResourceToken { id, generation: 1, kind: ResourceKind::Texture2D as u16, flags: 0 },
                gpu_addr: NmGpuAddress { va, address_space_generation: as_gen, size_bytes, align_bytes: 4096, flags: 0 },
                visibility: NmVisibilityContract {
                    coherency_mode: CoherencyMode::OwnedCoherent as u32,
                    cpu_access_mask: 3,
                    gpu_access_mask: 3,
                    capability_flags: visibility_flags::UBWC_APPROVED_BY_BACKEND,
                },
                layout: layout as u16,
                pixel_format: format as u16,
                width: n(3) as u32,
                height: n(4) as u32,
                stride_bytes: stride as u32,
            },
            None,
            None,
        );
        let depth = n(1) >= 250;
        let main = texture(1, n(7), n(6), n(2), n(1), n(5));
        let extra = (n(9) > 0).then(|| texture(2, n(7) + (64 << 20), n(9), 1, 70, n(8)).unwrap());
        let Ok(main) = main else { refused += 1; println!("{} refused: {:?}", f[0], main.err()); continue };
        let clear = |texture, clear_value| RenderPassAttachment {
            texture,
            resolve_texture: None,
            load_action: LoadAction::Clear,
            store_action: StoreAction::Store,
            clear_value,
        };
        let color = if depth { extra } else { Some(main) };
        let mut plan = CommandPlan::new(301, BackendKind::XnuAdreno, 0, 1 | batch_flags::ALLOW_UBWC);
        plan.set_chip_id(0x4405_0a31);
        let desc = RenderPassDescriptor {
            color_attachments: color.into_iter().map(|t| clear(t, [0x3E80_0000, 0x3F00_0000, 0x3F40_0000, 0x3F80_0000])).collect(),
            depth_stencil_attachment: depth.then(|| clear(main, [0x3F80_0000, 0, 0, 0])),
            render_width: n(3) as u32,
            render_height: n(4) as u32,
            sample_count: 1,
            render_mode: RenderMode::Sysmem,
            stencil_clear_value: 0,
            stencil_flags: 0,
        };
        let batch = plan
            .begin_render_pass_with_desc(desc, true)
            .map_err(|e| format!("{e:?}"))
            .and_then(|_| plan.end_render_pass().map_err(|e| format!("{e:?}")))
            .and_then(|_| plan.freeze_to_batch(&reg, &mut cache, as_gen).map_err(|e| format!("{e:?}")));
        match batch {
            Ok(b) => { std::fs::write(format!("{out}/{}.batch", f[0]), &b.batch_bytes).unwrap(); made += 1; }
            Err(e) => { refused += 1; println!("{} refused: {e}", f[0]); }
        }
    }
    println!("{made} batches, {refused} refused");
}
