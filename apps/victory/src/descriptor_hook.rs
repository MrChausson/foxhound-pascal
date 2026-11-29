//! Layer 1, step 1a/1b: the title's descriptor flush at `0x4ECC830`.
//!
//! The title's function `(pointer in rcx, type in edx)`:
//! - type 0 (CBV/SRV/UAV): `clwb` over the cache lines of one descriptor increment
//!   (`[0x75E7000]`) at the pointer; on a PC the stores are coherent, nothing is needed;
//! - any other type: `device->CopyDescriptorsSimple(1, pointer + [0x75E7010], pointer, 1)`
//!   (device vtable slot `0xC0`; the device pointer is `[0x8759D00]`; the heap type 1
//!   goes in `[rsp+0x20]`).
//!
//! Ours does the same for type 0 (nothing) and the same copy for the other types, and
//! tells `victory_gpu::descriptor::notify` which records the title wrote. The heap sync
//! still scans; with `VICTORY_LAYER_DESCRIPTORS=check` the notifications are counted
//! beside the scan, and with `1` they are meant to replace it (next step).
//!
//! Ported from `cyberclanker/victory-rhi`'s `victory-rhi/src/descriptor_flush.rs`
//! (GPL-3.0), the site bytes and globals checked against the retail `1.0.2.1` image.

use std::sync::atomic::{AtomicUsize, Ordering::Relaxed};

/// The retail build's function, whole (`0x4ECC830..0x4ECC886`).
const SITE_RVA: usize = 0x4EC_C830;
const EXPECTED: [u8; 86] = [
    0x48, 0x83, 0xEC, 0x28, 0x49, 0x89, 0xC9, 0x85, 0xD2, 0x75, 0x22, 0x8B, 0x05, 0xBF, 0xA7, 0x71, 0x02, 0x49,
    0x8D, 0x44, 0x01, 0xFF, 0x49, 0x83, 0xE1, 0xC0, 0x66, 0x41, 0x0F, 0xAE, 0x31, 0x49, 0x83, 0xC1, 0x40, 0x49,
    0x39, 0xC1, 0x76, 0xF2, 0x48, 0x83, 0xC4, 0x28, 0xC3, 0x48, 0x8B, 0x0D, 0x9C, 0xD4, 0x88, 0x03, 0x4C, 0x8B,
    0x05, 0xA5, 0xA7, 0x71, 0x02, 0xBA, 0x01, 0x00, 0x00, 0x00, 0x48, 0x8B, 0x01, 0x4D, 0x01, 0xC8, 0xC7, 0x44,
    0x24, 0x20, 0x01, 0x00, 0x00, 0x00, 0xFF, 0x90, 0xC0, 0x00, 0x00, 0x00, 0xEB, 0xD2,
];
/// The title's device pointer (also the target of the ten adjacent copies).
const DEVICE: usize = 0x875_9D00;
/// Distance from the staging samplers to the shader-visible ones.
const DELTA: usize = 0x75E_7010;
/// The device's `CopyDescriptorsSimple` (byte offset in its table).
const COPY_SLOT: usize = 0xC0;
/// The increment of one descriptor record, in bytes, as the title loads it for type 0.
const INCREMENT: usize = 0x75E_7000;

static BASE: AtomicUsize = AtomicUsize::new(0);

/// Installs the replacement before any title code runs, when
/// `VICTORY_LAYER_DESCRIPTORS` is `1` or `check`; nothing otherwise.
pub fn install(base: usize, size: usize) {
    let Some(mode) = std::env::var("VICTORY_LAYER_DESCRIPTORS").ok() else {
        return;
    };
    let check = match mode.trim() {
        "1" => false,
        "check" => true,
        _ => return,
    };
    let end = SITE_RVA.checked_add(EXPECTED.len()).filter(|&e| e <= size);
    if end.is_none() {
        eprintln!("VIctory: descriptor hook: the site at title+{SITE_RVA:#x} lies outside the image ({size} bytes)");
        return;
    }
    let at = base + SITE_RVA;
    // SAFETY: the range lies inside the mapped image, checked above.
    let actual = unsafe { std::slice::from_raw_parts(at as *const u8, EXPECTED.len()) };
    if actual != EXPECTED {
        eprintln!("VIctory: descriptor hook: the bytes at title+{SITE_RVA:#x} are not the retail 1.0.2.1 ones; the title is left alone");
        return;
    }
    BASE.store(base, Relaxed);
    victory_gpu::descriptor::notify::enable(check);
    let target = descriptor_flush as *const () as usize;
    let mut jump = [0u8; 12];
    jump[0] = 0x48;
    jump[1] = 0xB8;
    jump[2..10].copy_from_slice(&(target as u64).to_le_bytes());
    jump[10] = 0xFF;
    jump[11] = 0xE0;
    let mut old = 0u32;
    // SAFETY: the code page of the mapped image; the original protection is put back.
    unsafe {
        use windows_sys::Win32::System::Memory::{PAGE_EXECUTE_READWRITE, VirtualProtect};
        if VirtualProtect(at as *const _, jump.len(), PAGE_EXECUTE_READWRITE, &mut old) == 0 {
            eprintln!("VIctory: descriptor hook: the code page is not writable: {}", std::io::Error::last_os_error());
            return;
        }
        std::ptr::copy_nonoverlapping(jump.as_ptr(), at as *mut u8, jump.len());
        let mut back = 0u32;
        VirtualProtect(at as *const _, jump.len(), old, &mut back);
    }
    eprintln!(
        "VIctory: descriptor flush hooked ({}) at title+{SITE_RVA:#x}; notifications go to the heap sync",
        if check { "VICTORY_LAYER_DESCRIPTORS=check" } else { "VICTORY_LAYER_DESCRIPTORS=1" }
    );
}

/// `CopyDescriptorsSimple(this, count, dest, source, heap type)` as the title's device exposes it.
type CopySimple = unsafe extern "win64" fn(device: usize, count: u32, dest: usize, source: usize, ty: u32);

/// The replacement. Type 0 notifies the record; other types copy the sampler as the title did.
#[inline(never)]
pub extern "win64" fn descriptor_flush(ptr: usize, ty: u32) {
    if ty == 0 {
        let base = BASE.load(Relaxed);
        if base == 0 {
            return;
        }
        // SAFETY: the title's increment global in the mapped image.
        let step = unsafe { std::ptr::read_volatile((base + INCREMENT) as *const u32) } as usize;
        if step > 0 {
            victory_gpu::descriptor::notify::written_at(2, ptr, step);
        }
        return;
    }
    let base = BASE.load(Relaxed);
    if base == 0 {
        return;
    }
    // SAFETY: the title's own globals in the mapped image, read as the original did; the
    // device object's table slot is called with the original's arguments (one descriptor,
    // destination, source, heap type 1).
    unsafe {
        let device = std::ptr::read_volatile((base + DEVICE) as *const usize);
        let delta = std::ptr::read_volatile((base + DELTA) as *const usize);
        // The sampler goes to the shader-visible heap at `ptr + delta`; its host copy
        // is synced from this record too (the descriptor step is the same 32 bytes).
        let step = std::ptr::read_volatile((base + INCREMENT) as *const u32) as usize;
        if step > 0 {
            victory_gpu::descriptor::notify::written_at(2, ptr.wrapping_add(delta), step);
        }
        let table = std::ptr::read(device as *const usize);
        let copy: CopySimple = std::mem::transmute(std::ptr::read((table + COPY_SLOT) as *const usize));
        copy(device, 1, ptr.wrapping_add(delta), ptr, 1);
    }
}
