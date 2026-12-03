//! ISH WASM ABI 演示模块（P5）。
//!
//! 这是插件作者可参考的最小实现，用 Rust `no_std` 编写，编译命令：
//!   cargo build --release --target wasm32-unknown-unknown
//!
//! ISH WASM ABI 约定（见 Sources/ISHApp/Services/WasmExecutor.swift）：
//! - 模块导出线性内存 `memory`（wasm32-unknown-unknown cdylib 默认导出）。
//! - 可选导出 `allocate(size:i32)->i32`：宿主用它分配输入缓冲区；本模块提供静态缓冲区。
//! - 导出函数 `run(ptr:i32, len:i32)->i64`：ptr/len 指向输入 JSON；
//!   返回 i64 的高 32 位为结果指针、低 32 位为结果长度。
//! - 本演示统计输入字节数并输出富结果表格（P4 的 ishRich 约定）。
//! - 沙盒：本模块没有文件 / 网络能力，仅做纯内存计算。

#![no_std]

use core::panic::PanicInfo;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

const CAP: usize = 64 * 1024;
static mut INPUT_BUF: [u8; CAP] = [0; CAP];
static mut OUTPUT_BUF: [u8; CAP] = [0; CAP];

/// 宿主在写入输入 JSON 前调用，取得输入缓冲区指针。
#[no_mangle]
pub extern "C" fn allocate(size: i32) -> i32 {
    if size < 0 || size as usize > CAP {
        return 0;
    }
    core::ptr::addr_of_mut!(INPUT_BUF) as i32
}

/// 通过原始指针写字节，避免创建指向 static mut 的引用。
unsafe fn put(base: *mut u8, pos: &mut usize, bytes: &[u8]) {
    for &b in bytes {
        if *pos < CAP {
            base.add(*pos).write(b);
            *pos += 1;
        }
    }
}

unsafe fn put_usize(base: *mut u8, pos: &mut usize, mut value: usize) {
    if value == 0 {
        if *pos < CAP {
            base.add(*pos).write(b'0');
            *pos += 1;
        }
        return;
    }
    let mut digits = [0u8; 20];
    let mut n = 0usize;
    while value > 0 {
        digits[n] = b'0' + (value % 10) as u8;
        value /= 10;
        n += 1;
    }
    while n > 0 {
        n -= 1;
        if *pos < CAP {
            base.add(*pos).write(digits[n]);
            *pos += 1;
        }
    }
}

/// ISH 工具入口：统计输入字节数与其中可转大写的 ASCII 小写字母数，
/// 包装成 P4 富结果表格 JSON 返回。
#[no_mangle]
pub extern "C" fn run(ptr: i32, len: i32) -> i64 {
    let len = if len < 0 { 0 } else { (len as usize).min(CAP) };
    let input: &[u8] = if len == 0 {
        &[]
    } else {
        unsafe { core::slice::from_raw_parts(ptr as *const u8, len) }
    };

    let mut uppercase_candidates = 0usize;
    for &b in input {
        if b.is_ascii_lowercase() {
            uppercase_candidates += 1;
        }
    }

    // 富结果 JSON 分段拼接：含中文的段用 &str.as_bytes()（UTF-8），纯 ASCII 段用字节串。
    const HEAD: &str = "{\"modelText\":\"WASM 模块已在本地沙盒处理输入。\",\"ishRich\":{\"type\":\"table\",\"title\":\"WASM 字节统计\",\"headers\":[\"指标\",\"数值\"],\"rows\":[[\"输入字节\",\"";
    const MID: &str = "\"],[\"可转大写字节\",\"";
    const TAIL: &str = "\"],[\"来源\",\"Rust WASM 模块\"]]}}";

    unsafe {
        let base = core::ptr::addr_of_mut!(OUTPUT_BUF) as *mut u8;
        let mut p = 0usize;
        put(base, &mut p, HEAD.as_bytes());
        put_usize(base, &mut p, len);
        put(base, &mut p, MID.as_bytes());
        put_usize(base, &mut p, uppercase_candidates);
        put(base, &mut p, TAIL.as_bytes());

        let out_ptr = base as i32;
        ((out_ptr as i64) << 32) | (p as i64)
    }
}
