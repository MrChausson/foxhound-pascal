//! The title's constant ring, mirrored in upload memory the card reads
//! directly (`VICTORY_RING_UPLOAD`, off without it).
//!
//! The title carves a ring of 32 blocks of 256 KiB (8 MiB by default) out of
//! the physical pages it maps (`0x1E86440`), then suballocates every draw's
//! constants and descriptor tables from it (`0x4D9F450`, `0x4D9F510`). Its
//! GPU address is `[0x75DF138] + (pointer - [0x75DF140])`. The layer used to
//! treat the ring as any other title buffer: a copy in the card's memory,
//! write-watched and refreshed before each draw, with waits for the card
//! where a shader may have written it.
//!
//! Here only that ring is mirrored, whole, into one persistent buffer of
//! `D3D12_HEAP_TYPE_UPLOAD` memory (8 MiB). The title's own CPU and GPU
//! pointers do not move: the layer translates an address inside the ring to
//! the upload buffer's GPU address when a root view or a buffer view names
//! it, and copies the ring's bytes into the upload buffer once before a
//! submission's lists run. Nothing is write-watched, waited for, or copied
//! back for the ring. The blocks are the title's own recycling unit: it does
//! not write a block again before the fence that read it has passed, so the
//! mirror can be overwritten in place with the same lifetime.
//!
//! What stays as it was: descriptor tables (the title writes them into the
//! ring too). The layer reads their bytes on the CPU and builds its own host
//! heap from them; they never go to the card as a table, so they need no
//! mirror. The buffer resource the title makes over the ring and the two
//! regions after it (`0x75DF108`) stays a title resource; the ranges outside
//! the ring are left to the layer's usual path.

use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_UNKNOWN, DXGI_SAMPLE_DESC};
use windows_sys::Win32::System::Memory::{PAGE_READWRITE, VirtualProtect};

use crate::shadow::Shadow;

/// The title's ring globals (retail `1.0.2.1`, from `docs/rhi-map.md` 7.4).
const CPU_BASE: usize = 0x75DF_140;
const GPU_BASE: usize = 0x75DF_138;
const TOTAL: usize = 0x75DF_1D0;
const BLOCKS: usize = 0x75DF_1C8;
const BLOCK_SIZE: usize = 0x75DF_1CC;
const ALLOC_BASE: usize = 0x75DF_1B8;
const A_BYTES: usize = 0x75DF_190;
const RING_BYTES: usize = 0x75DF_168;
const AFTER_1: usize = 0x75DF_148;
const AFTER_2: usize = 0x75DF_150;

/// The bump body both the graphics and the compute allocator end in (the
/// compute thunk `0x555DF00` adds its context offset and jumps here). It
/// returns the CPU pointer in `rax`; marking the block it touched is enough
/// to copy it.
const BUMP: usize = 0x4D9D_9A0;
const BUMP_BYTES: [u8; 16] = [
    0x4C, 0x8B, 0x91, 0x90, 0x00, 0x00, 0x00, 0x4C, 0x8B, 0x1D, 0x0A, 0x18, 0x84, 0x02, 0x89, 0xD0,
];

/// 8,192 blocks (512 MiB at 64 KiB, 1 GiB at 128 KiB).
const MOST_BLOCKS: usize = 8_192;
static DIRTY: [AtomicU64; MOST_BLOCKS / 64] = [const { AtomicU64::new(0) }; MOST_BLOCKS / 64];
static BLOCK: AtomicU64 = AtomicU64::new(0);

/// The most the mirror may take: the ring is 8 MiB by default, 32 blocks at
/// most; a larger read means the globals were not those of this build.
const MOST: u64 = 512 << 20;

static Image: AtomicUsize = AtomicUsize::new(0);
static Bounds: [AtomicU64; 2] = [const { AtomicU64::new(0) }; 2];
static Cpu: AtomicU64 = AtomicU64::new(0);
static Len: AtomicU64 = AtomicU64::new(0);
static Data: AtomicUsize = AtomicUsize::new(0);
static Mirror: OnceLock<Arc<Shadow>> = OnceLock::new();
static Ensure: Mutex<()> = Mutex::new(());

/// Copies since the last frame line, bytes, nanoseconds, and the last size.
static Stats: [AtomicU64; 4] = [const { AtomicU64::new(0) }; 4];

fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| {
        std::env::var("VICTORY_RING_UPLOAD").is_ok_and(|v| {
            let v = v.trim();
            v == "1" || v == "check"
        })
    })
}

/// Remembers the mapped image; called before the title runs. The ring's
/// globals are zero then, so the mirror itself waits for the first address
/// inside the ring (`shadow_for`) or the first submission.
pub fn install(base: usize, size: usize) {
    if !on() {
        return;
    }
    if CPU_BASE + 8 > size || TOTAL + 8 > size {
        eprintln!("VIctory: ring upload: the globals lie outside the image ({size} bytes)");
        return;
    }
    Image.store(base, Ordering::Release);
    install_hooks(base, size);
    let mode = std::env::var("VICTORY_RING_UPLOAD").unwrap_or_default();
    eprintln!("VIctory: constant ring upload armed (VICTORY_RING_UPLOAD={mode})");
}

fn read_u64(rva: usize) -> u64 {
    let base = Image.load(Ordering::Acquire);
    if base == 0 {
        return 0;
    }
    // SAFETY: the range was checked at install; the image stays mapped.
    unsafe { std::ptr::read_volatile((base + rva) as *const u64) }
}

fn read_u32(rva: usize) -> u32 {
    let base = Image.load(Ordering::Acquire);
    if base == 0 {
        return 0;
    }
    // SAFETY: the range was checked at install; the image stays mapped.
    unsafe { std::ptr::read_volatile((base + rva) as *const u32) }
}

/// The mirror, if `[address, address + len)` lies in the ring.
pub(crate) fn shadow_for(address: u64, len: u64) -> Option<Arc<Shadow>> {
    if Image.load(Ordering::Acquire) == 0 {
        return None;
    }
    let start = Bounds[0].load(Ordering::Acquire);
    if start == 0 {
        ensure();
    }
    let start = Bounds[0].load(Ordering::Acquire);
    if start == 0 {
        return None;
    }
    let end = Bounds[1].load(Ordering::Relaxed);
    let end_of = address.checked_add(len.max(1))?;
    if address < start || end_of > end {
        return None;
    }
    Mirror.get().cloned()
}

/// Makes the upload buffer on first use, once the title has carved the ring.
fn ensure() {
    let _one = Ensure.lock().unwrap_or_else(|e| e.into_inner());
    if Bounds[0].load(Ordering::Acquire) != 0 {
        return;
    }
    let (cpu, gpu, total) = (read_u64(CPU_BASE), read_u64(GPU_BASE), read_u64(TOTAL));
    if cpu == 0 || total == 0 {
        return;
    }
    if total > MOST {
        eprintln!("VIctory: ring upload: the ring ({total} bytes) is larger than the cap; left alone");
        return;
    }
    let gpu = if gpu == 0 { cpu } else { gpu };
    let Some(host) = crate::host::host() else {
        return;
    };
    let heap = D3D12_HEAP_PROPERTIES {
        Type: D3D12_HEAP_TYPE_UPLOAD,
        ..Default::default()
    };
    let desc = D3D12_RESOURCE_DESC {
        Dimension: D3D12_RESOURCE_DIMENSION_BUFFER,
        Width: total,
        Height: 1,
        DepthOrArraySize: 1,
        MipLevels: 1,
        SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
        Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR,
        Format: DXGI_FORMAT_UNKNOWN,
        Flags: D3D12_RESOURCE_FLAG_NONE,
        ..Default::default()
    };
    let mut buffer: Option<ID3D12Resource> = None;
    // SAFETY: plain creation of a buffer the card only reads.
    let made = unsafe {
        host.device
            .CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &desc, D3D12_RESOURCE_STATE_GENERIC_READ, None, &mut buffer)
    };
    let (Ok(()), Some(buffer)) = (made, buffer) else {
        eprintln!("VIctory: ring upload: the upload buffer could not be made; the ring is left to the layer's copies");
        return;
    };
    crate::host::name(&buffer, || format!("the title's constant ring {gpu:#x}+{total:#x} in upload memory"));
    let mut data = std::ptr::null_mut();
    // SAFETY: the buffer is alive and is an upload buffer; the mapping lasts
    // as long as the buffer (it is never unmapped).
    if let Err(e) = unsafe { buffer.Map(0, None, Some(&mut data)) } {
        eprintln!("VIctory: ring upload: the upload buffer could not be mapped: {e}");
        return;
    }
    // SAFETY: a live buffer.
    let gpu_upload = unsafe { buffer.GetGPUVirtualAddress() };
    if gpu_upload == 0 || data.is_null() {
        eprintln!("VIctory: ring upload: the upload buffer has no GPU address; left alone");
        return;
    }
    let shadow = Arc::new(Shadow::mirror(buffer, data.cast(), gpu_upload, gpu, total));
    let block = u64::from(read_u32(BLOCK_SIZE)).max(1);
    Cpu.store(cpu, Ordering::Relaxed);
    Len.store(total, Ordering::Relaxed);
    Data.store(data as usize, Ordering::Relaxed);
    BLOCK.store(block, Ordering::Relaxed);
    // Everything the ring holds before the hooks see an allocation is copied
    // once: the whole range starts dirty.
    let blocks = total.div_ceil(block).min(MOST_BLOCKS as u64) as usize;
    for (i, word) in DIRTY.iter().enumerate() {
        let bits = blocks.saturating_sub(i * 64).min(64) as u32;
        word.store(if bits == 64 { u64::MAX } else { (1u64 << bits) - 1 }, Ordering::Relaxed);
    }
    let _ = Mirror.set(shadow);
    // The end first: a reader that sees a start has an end.
    Bounds[1].store(gpu.saturating_add(total), Ordering::Relaxed);
    Bounds[0].store(gpu, Ordering::Release);
    let after_1 = read_u64(AFTER_1);
    let after_2 = read_u64(AFTER_2);
    tracing::info!(
        cpu = format_args!("{cpu:#x}"),
        gpu = format_args!("{gpu:#x}"),
        upload = format_args!("{gpu_upload:#x}"),
        total,
        blocks = read_u32(BLOCKS),
        block_size = read_u32(BLOCK_SIZE),
        alloc_base = format_args!("{:#x}", read_u64(ALLOC_BASE)),
        a_bytes = read_u64(A_BYTES),
        ring_bytes = read_u64(RING_BYTES),
        after_1 = format_args!("{after_1:#x}"),
        after_2 = format_args!("{after_2:#x}"),
        "the title's constant ring is mirrored in upload memory the card reads"
    );
}

/// Before a submission's lists run: the ring's bytes go into the upload
/// buffer, whole. The title's blocks are not written again before the fence
/// that read them has passed, so the same bytes may be put over a block a
/// flight still reads.
pub(crate) fn before_submit() {
    if Image.load(Ordering::Acquire) == 0 {
        return;
    }
    if Bounds[0].load(Ordering::Acquire) == 0 {
        ensure();
    }
    let (data, src, len) = (Data.load(Ordering::Acquire), Cpu.load(Ordering::Relaxed), Len.load(Ordering::Relaxed));
    if data == 0 || src == 0 || len == 0 {
        return;
    }
    let block = BLOCK.load(Ordering::Relaxed);
    if block == 0 {
        return;
    }
    let started = std::time::Instant::now();
    let mut moved = 0u64;
    for (i, word) in DIRTY.iter().enumerate() {
        let mut bits = word.swap(0, Ordering::AcqRel);
        while bits != 0 {
            let b = bits.trailing_zeros() as usize;
            bits &= bits - 1;
            let at = (i * 64 + b) as u64 * block;
            if at >= len {
                continue;
            }
            let n = block.min(len - at) as usize;
            crate::host::copy_mapped((data as usize + at as usize) as *mut u8, (src as usize + at as usize) as *const u8, n, false);
            moved += n as u64;
        }
    }
    if moved == 0 {
        return;
    }
    Stats[0].fetch_add(1, Ordering::Relaxed);
    Stats[1].fetch_add(moved, Ordering::Relaxed);
    Stats[2].fetch_add(started.elapsed().as_nanos() as u64, Ordering::Relaxed);
    Stats[3].store(len, Ordering::Relaxed);
}

/// Marks the ring block that holds `[at, at + len)` for the next copy.
fn mark(at: usize, len: usize) {
    if at == 0 || len == 0 {
        return;
    }
    let base = Cpu.load(Ordering::Relaxed);
    if base == 0 {
        ensure();
    }
    let (base, total, block) = (Cpu.load(Ordering::Relaxed), Len.load(Ordering::Relaxed), BLOCK.load(Ordering::Relaxed));
    if base == 0 || block == 0 || (at as u64) < base || (at as u64) >= base + total {
        return;
    }
    let first = ((at as u64 - base) / block) as usize;
    let last = ((at as u64 + len as u64 - 1 - base) / block) as usize;
    for i in first..=last.min(MOST_BLOCKS - 1) {
        DIRTY[i / 64].fetch_or(1u64 << (i % 64), Ordering::Relaxed);
    }
}

/// The two allocators, wrapped: the original runs from a trampoline, then
/// the block it returned is marked.
type Bump = extern "win64" fn(usize, u32, u32) -> usize;

#[inline(never)]
extern "win64" fn bump(l: usize, size: u32, align: u32) -> usize {
    // The body of 0x4D9D9A0, written out: the ring base, the per-context
    // cursor and room, a bump down aligned to `align`. 0 when no room.
    let base = read_u64(ALLOC_BASE);
    if base == 0 {
        return 0;
    }
    // SAFETY: `l` is the title's own per-context ring object.
    let (cursor, room) = unsafe { (((l + 0x90) as *const u64).read(), ((l + 0x98) as *const u32).read()) };
    let mask = u64::from(align).wrapping_sub(1);
    let offset = cursor.wrapping_sub(base.wrapping_add(u64::from(size)));
    let new_cursor = base.wrapping_add(!mask & offset);
    let used = (cursor as u32).wrapping_sub(new_cursor as u32);
    let Some(new_room) = room.checked_sub(used) else {
        return 0;
    };
    // SAFETY: as above.
    unsafe {
        ((l + 0x90) as *mut u64).write(new_cursor);
        ((l + 0x98) as *mut u32).write(new_room);
    }
    mark(new_cursor as usize, size as usize);
    new_cursor as usize
}

fn jump(at: usize, to: usize) {
    let mut jump = [0u8; 12];
    jump[0] = 0x48;
    jump[1] = 0xB8;
    jump[2..10].copy_from_slice(&(to as u64).to_le_bytes());
    jump[10] = 0xFF;
    jump[11] = 0xE0;
    let mut old = 0u32;
    // SAFETY: the code page of the mapped image; the original protection is put back.
    unsafe {
        if VirtualProtect(at as *const _, jump.len(), PAGE_READWRITE, &mut old) == 0 {
            eprintln!("VIctory: ring upload: the code page at {at:#x} is not writable");
            return;
        }
        std::ptr::copy_nonoverlapping(jump.as_ptr(), at as *mut u8, jump.len());
        let mut back = 0u32;
        VirtualProtect(at as *const _, jump.len(), old, &mut back);
    }
}

/// Installs the wrap when the bytes are the retail ones.
fn install_hooks(base: usize, size: usize) {
    if BUMP + 16 > size {
        eprintln!("VIctory: ring upload: the bump lies outside the image");
        return;
    }
    // SAFETY: the range lies inside the mapped image.
    let g = unsafe { std::slice::from_raw_parts((base + BUMP) as *const u8, 16) };
    if g != BUMP_BYTES {
        eprintln!("VIctory: ring upload: the bump bytes are not the retail 1.0.2.1 ones; not hooked");
        return;
    }
    jump(base + BUMP, bump as usize);
    eprintln!("VIctory: ring upload: the ring bump is wrapped (0x{BUMP:x})");
}

/// With the frame line: the ring mirror's copies, bytes and time.
pub(crate) fn line(frames: f64) {
    let [copies, bytes, nanos, size] = [0, 1, 2, 3].map(|i| Stats[i].swap(0, Ordering::Relaxed));
    if copies == 0 && bytes == 0 {
        return;
    }
    tracing::info!(
        "constant ring in upload memory: {:.1} copies a frame, {:.1} MB, {:.2} ms; {} MiB mirrored",
        copies as f64 / frames,
        bytes as f64 / 1e6 / frames,
        nanos as f64 / 1e6 / frames,
        size >> 20
    );
}
