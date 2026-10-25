//! thumbdec —— 把缩略图缓存里的 JPEG 页裁成 240×135 的 BGRA 图块。
//!
//! 由 mpv 的 Lua 脚本通过 LuaJIT FFI 直接加载（进程内调用），用来替代
//! “每次悬停都启动一个 ffmpeg.exe”的路径：
//!   ffmpeg 启动 ≈ 48ms（26ms 进程创建 + 22ms 初始化）+ 解码 ≈ 16ms
//!   → 本 DLL：单页解码 ≈ 6–8ms，命中页缓存后 ≈ 0.2ms（不含写盘）
//!
//! 只做一件事：读 JPEG 页（MJPEG，4:2:2 / 4:2:0 / 4:4:4）→ 解码为 RGB →
//! 裁出指定矩形 → 转 BGRA（A=255）→ 原子写盘（.tmp + rename）。
//!
//! 缓存与线程：
//! - 页缓存按 (路径, 大小, mtime) 做 key；
//! - 上限是**自适应**的：`cap = max(页大小, min(budget, 页大小 × max_pages))`，
//!   所以小页能放 4 页、20×20 的大页只放 1 页，不会因为网格变化爆内存；
//! - 单张 JPEG 的解码本身是顺序的（zune-jpeg 不支持切片并行），所以“多线程”
//!   用在**相邻页预解码**：`td_preload_async` 在线程里解码下一页/上一页，
//!   用户再移到相邻页时直接命中缓存（≈1ms）。
//! - `td_clear` 会递增 epoch，尚未完成的预解码结果会被丢弃（切文件安全）。
//!
//! 设计约束：
//! - 不 panic 穿过 FFI：所有入口 catch_unwind，失败返回负错误码。
//! - 所有内存都在 DLL 内分配/释放，Lua 只传路径和整数。
//! - 调用方是 mpv 的脚本线程；缓存与 inflight 集合用 Mutex 保护。

use std::collections::{HashMap, VecDeque};
use std::ffi::CStr;
use std::fs;
use std::io::Write;
use std::os::raw::{c_char, c_int, c_longlong};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::UNIX_EPOCH;

use zune_jpeg::zune_core::bytestream::ZCursor;
use zune_jpeg::JpegDecoder;

const MB: usize = 1024 * 1024;
const DEF_BUDGET_MB: usize = 64;
const DEF_MAX_PAGES: usize = 4;

static VERSION: &[u8] = b"thumbdec 0.2.0\0";

struct Page {
    key: String,
    w: usize,
    h: usize,
    rgb: Vec<u8>,
}

struct Cache {
    pages: VecDeque<Page>,
    bytes: usize,
    budget: usize,   // 字节上限预算
    max_pages: usize, // 自适应上限考虑的最大页数
    inflight: HashMap<String, u64>,
}

static CACHE: Mutex<Option<Cache>> = Mutex::new(None);
static EPOCH: AtomicU64 = AtomicU64::new(0);

fn new_cache() -> Cache {
    Cache {
        pages: VecDeque::new(),
        bytes: 0,
        budget: DEF_BUDGET_MB * MB,
        max_pages: DEF_MAX_PAGES,
        inflight: HashMap::new(),
    }
}

/// 自适应上限：至少放 1 页，最多 `max_pages` 页，但不超过 budget。
fn cap_for(page_bytes: usize, budget: usize, max_pages: usize) -> usize {
    page_bytes
        .saturating_mul(max_pages.max(1))
        .min(budget)
        .max(page_bytes)
}

fn cache_key(path: &str) -> Option<String> {
    let md = fs::metadata(path).ok()?;
    let mtime = md
        .modified()
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()?
        .as_secs();
    Some(format!("{}|{}|{}", path, md.len(), mtime))
}

fn load_page(path: &str) -> Result<(usize, usize, Vec<u8>), c_int> {
    let data = fs::read(path).map_err(|_| -2)?;
    let mut dec = JpegDecoder::new(ZCursor::new(&data));
    let pixels = dec.decode().map_err(|_| -3)?;
    let info = dec.info().ok_or(-3)?;
    let w = info.width as usize;
    let h = info.height as usize;
    let comps = info.components as usize;
    if comps != 3 || w == 0 || h == 0 || pixels.len() != w * h * 3 {
        return Err(-4);
    }
    Ok((w, h, pixels))
}

fn insert(cache: &mut Cache, page: Page) {
    // 同 key 的旧页先移除（重新生成后 mtime 变了，key 也会变，这里是兜底）
    if let Some(pos) = cache.pages.iter().position(|p| p.key == page.key) {
        if let Some(old) = cache.pages.remove(pos) {
            cache.bytes = cache.bytes.saturating_sub(old.rgb.len());
        }
    }
    let cap = cap_for(page.rgb.len(), cache.budget, cache.max_pages);
    while cache.bytes + page.rgb.len() > cap && !cache.pages.is_empty() {
        if let Some(old) = cache.pages.pop_front() {
            cache.bytes = cache.bytes.saturating_sub(old.rgb.len());
        }
    }
    cache.bytes += page.rgb.len();
    cache.pages.push_back(page);
}

fn build_tile(page: &Page, x: usize, y: usize, w: usize, h: usize) -> Result<Vec<u8>, c_int> {
    if w == 0 || h == 0 || x + w > page.w || y + h > page.h {
        return Err(-6);
    }
    let mut buf = vec![0u8; w * h * 4];
    for row in 0..h {
        let src_row = ((y + row) * page.w + x) * 3;
        let dst_row = row * w * 4;
        for col in 0..w {
            let s = src_row + col * 3;
            let d = dst_row + col * 4;
            buf[d] = page.rgb[s + 2];
            buf[d + 1] = page.rgb[s + 1];
            buf[d + 2] = page.rgb[s];
            buf[d + 3] = 255;
        }
    }
    Ok(buf)
}

fn write_atomic(path: &str, data: &[u8]) -> Result<(), c_int> {
    let tmp = format!("{}.tmp", path);
    {
        let mut f = fs::File::create(&tmp).map_err(|_| -7)?;
        f.write_all(data).map_err(|_| -7)?;
        f.flush().ok();
    }
    if cfg!(windows) {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).map_err(|_| {
        let _ = fs::remove_file(&tmp);
        -7
    })
}

/// 命中缓存就直接取图块；未命中时在锁外解码，再插入缓存。
/// 返回的是图块 BGRA 数据，写盘在锁外完成。
fn render_tile(path: &str, x: usize, y: usize, w: usize, h: usize) -> Result<Vec<u8>, c_int> {
    let key = cache_key(path).ok_or(-2)?;

    // 1. 命中：在锁内拷出图块（129KB），并刷新 LRU
    if let Ok(mut guard) = CACHE.lock() {
        let cache = guard.get_or_insert_with(new_cache);
        if let Some(pos) = cache.pages.iter().position(|p| p.key == key) {
            let page = cache.pages.remove(pos).expect("position");
            let out = build_tile(&page, x, y, w, h);
            cache.pages.push_back(page);
            return out;
        }
    }

    // 2. 未命中：解码不持锁，避免阻塞预解码线程
    let (pw, ph, rgb) = load_page(path)?;
    let page = Page {
        key: key.clone(),
        w: pw,
        h: ph,
        rgb,
    };
    let out = build_tile(&page, x, y, w, h);

    // 3. 插入（即使越界也把页留下，下次不用重复解码）
    if let Ok(mut guard) = CACHE.lock() {
        let cache = guard.get_or_insert_with(new_cache);
        insert(cache, page);
    }
    out
}

fn ensure_cached(path: &str) -> Result<(), c_int> {
    let key = cache_key(path).ok_or(-2)?;
    {
        if let Ok(mut guard) = CACHE.lock() {
            let cache = guard.get_or_insert_with(new_cache);
            if cache.pages.iter().any(|p| p.key == key) {
                return Ok(());
            }
        }
    }
    let (w, h, rgb) = load_page(path)?;
    if let Ok(mut guard) = CACHE.lock() {
        let cache = guard.get_or_insert_with(new_cache);
        insert(
            cache,
            Page {
                key,
                w,
                h,
                rgb,
            },
        );
    }
    Ok(())
}

fn cstr_arg<'a>(p: *const c_char) -> Result<&'a str, c_int> {
    if p.is_null() {
        return Err(-1);
    }
    unsafe { CStr::from_ptr(p) }.to_str().map_err(|_| -1)
}

/// 解码页并把矩形 (x,y,w,h) 写成 BGRA 文件。
/// 返回 0 成功；-1 参数错误；-2 读页失败；-3 JPEG 解码失败；
/// -4 像素格式不支持；-5 缓存锁失败；-6 越界；-7 写盘失败；-100 panic。
#[no_mangle]
pub extern "C" fn td_render_tile(
    page: *const c_char,
    x: c_int,
    y: c_int,
    w: c_int,
    h: c_int,
    out: *const c_char,
) -> c_int {
    catch_unwind(AssertUnwindSafe(|| {
        let page = match cstr_arg(page) {
            Ok(s) => s,
            Err(e) => return e,
        };
        let out = match cstr_arg(out) {
            Ok(s) => s,
            Err(e) => return e,
        };
        if x < 0 || y < 0 || w <= 0 || h <= 0 {
            return -1;
        }
        match render_tile(page, x as usize, y as usize, w as usize, h as usize) {
            Ok(buf) => match write_atomic(out, &buf) {
                Ok(()) => 0,
                Err(e) => e,
            },
            Err(e) => e,
        }
    }))
    .unwrap_or(-100)
}

/// 同步预热一页（内部用，Lua 一般用异步版本）。
#[no_mangle]
pub extern "C" fn td_preload(page: *const c_char) -> c_int {
    catch_unwind(AssertUnwindSafe(|| {
        let page = match cstr_arg(page) {
            Ok(s) => s,
            Err(e) => return e,
        };
        match ensure_cached(page) {
            Ok(()) => 0,
            Err(e) => e,
        }
    }))
    .unwrap_or(-100)
}

/// 异步预热一页（相邻页并行解码）。
/// 返回 0 已排队；1 已在缓存/正在解码；2 并发已满；负数为错误。
#[no_mangle]
pub extern "C" fn td_preload_async(page: *const c_char) -> c_int {
    catch_unwind(AssertUnwindSafe(|| {
        let path = match cstr_arg(page) {
            Ok(s) => s,
            Err(e) => return e,
        };
        let key = match cache_key(path) {
            Some(k) => k,
            None => return -2,
        };

        // 去重 + 并发上限（记录排队时的 epoch，切文件后旧任务不会误删新任务）
        let epoch = EPOCH.load(Ordering::SeqCst);
        {
            let mut guard = match CACHE.lock() {
                Ok(g) => g,
                Err(_) => return -5,
            };
            let cache = guard.get_or_insert_with(new_cache);
            if cache.pages.iter().any(|p| p.key == key) || cache.inflight.contains_key(&key) {
                return 1;
            }
            if cache.inflight.len() >= cache.max_pages.max(1) {
                return 2;
            }
            cache.inflight.insert(key.clone(), epoch);
        }

        let path = path.to_string();
        let worker_key = key.clone();
        let spawned = std::thread::Builder::new()
            .name("thumbdec-preload".into())
            .spawn(move || {
                let decoded = catch_unwind(AssertUnwindSafe(|| load_page(&path)));
                let page = match decoded {
                    Ok(Ok((w, h, rgb))) => Some(Page {
                        key: worker_key.clone(),
                        w,
                        h,
                        rgb,
                    }),
                    _ => None,
                };
                if let Ok(mut guard) = CACHE.lock() {
                    if let Some(cache) = guard.as_mut() {
                        if cache.inflight.get(&worker_key) == Some(&epoch) {
                            cache.inflight.remove(&worker_key);
                        }
                        if EPOCH.load(Ordering::SeqCst) == epoch {
                            if let Some(p) = page {
                                insert(cache, p);
                            }
                        }
                    }
                }
            });

        if spawned.is_err() {
            if let Ok(mut guard) = CACHE.lock() {
                if let Some(cache) = guard.as_mut() {
                    if cache.inflight.get(&key) == Some(&epoch) {
                        cache.inflight.remove(&key);
                    }
                }
            }
            return -8;
        }
        0
    }))
    .unwrap_or(-100)
}

/// 设置缓存预算与自适应页数。budget_mb 会被限制在 8–1024，max_pages 在 1–32。
#[no_mangle]
pub extern "C" fn td_set_limits(budget_mb: c_int, max_pages: c_int) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let budget = (budget_mb.clamp(8, 1024) as usize) * MB;
        let pages = max_pages.clamp(1, 32) as usize;
        if let Ok(mut guard) = CACHE.lock() {
            let cache = guard.get_or_insert_with(new_cache);
            cache.budget = budget;
            cache.max_pages = pages;
            // 调小预算时立即收缩（至少保留 1 页）
            while cache.bytes > cache.budget && cache.pages.len() > 1 {
                if let Some(old) = cache.pages.pop_front() {
                    cache.bytes = cache.bytes.saturating_sub(old.rgb.len());
                }
            }
        }
    }));
}

/// 清空页缓存（切文件/退出时调用），并让正在进行的预解码结果失效。
#[no_mangle]
pub extern "C" fn td_clear() {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        EPOCH.fetch_add(1, Ordering::SeqCst);
        if let Ok(mut guard) = CACHE.lock() {
            if let Some(cache) = guard.as_mut() {
                cache.pages.clear();
                cache.bytes = 0;
                cache.inflight.clear();
            }
        }
    }));
}

/// 当前缓存占用字节数（调试用）。
#[no_mangle]
pub extern "C" fn td_cache_bytes() -> c_longlong {
    catch_unwind(AssertUnwindSafe(|| {
        CACHE
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|c| c.bytes as c_longlong))
            .unwrap_or(0)
    }))
    .unwrap_or(0)
}

/// 当前缓存页数（调试用）。
#[no_mangle]
pub extern "C" fn td_cache_pages() -> c_int {
    catch_unwind(AssertUnwindSafe(|| {
        CACHE
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|c| c.pages.len() as c_int))
            .unwrap_or(0)
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn td_api_version() -> c_int {
    2
}

#[no_mangle]
pub extern "C" fn td_version() -> *const c_char {
    VERSION.as_ptr() as *const c_char
}
