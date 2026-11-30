//! The apps on the ring, on Windows: what the taskbar keeps, what is running
//! with a window of its own, each one's icon, and bringing one forward —
//! `AppRingData.swift` and `AppRingActivation.swift`, with the taskbar where
//! the Mac has the Dock.
//!
//! An app is known by its program's path, lower-cased: what a taskbar
//! shortcut points at and what a running process was started from are then
//! the same name, which is how a pinned app is found running.
//!
//! What it leaves out, knowingly. A Store app pinned to the taskbar keeps no
//! shortcut file — its pin is only in Explorer's own binary record — so it
//! shows once it is running, among the other open apps, and not before. And
//! the windows a Store app shares with ApplicationFrameHost are listed by
//! their title, one app per window, since the process behind them is the
//! host's.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;

use windows::core::{Interface, BOOL, HSTRING, PCWSTR};
use windows::Win32::Foundation::{CloseHandle, FILETIME, HWND, LPARAM, POINT, SIZE, WPARAM};
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED};
use windows::Win32::Graphics::Gdi::{DeleteObject, HGDIOBJ};
use windows::Win32::Storage::FileSystem::{GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW};
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, IPersistFile, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, STGM_READ,
};
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_BINARY};
use windows::Win32::System::Threading::{
    AttachThreadInput, GetCurrentProcessId, GetCurrentThreadId, GetProcessTimes, OpenProcess,
    PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::Shell::{
    IShellItemImageFactory, IShellLinkW, SHCreateItemFromParsingName, ShellLink, SIIGBF_ICONONLY,
};
use windows::Win32::UI::WindowsAndMessaging::{
    BringWindowToTop, EnumWindows, GetAncestor, GetClassNameW, GetForegroundWindow, GetWindow, GetWindowLongPtrW,
    GetWindowTextLengthW, GetWindowTextW, GetWindowThreadProcessId, IsIconic, IsWindowVisible, PeekMessageW,
    PostMessageW, SetForegroundWindow, ShowWindow, SwitchToThisWindow, WindowFromPoint, GA_ROOT, GWL_EXSTYLE,
    GW_OWNER, MSG, PM_NOREMOVE, SW_MINIMIZE, SW_RESTORE, WM_CLOSE, WM_USER, WS_EX_TOOLWINDOW,
};

use super::items::{Home, PinnedApp, RunningApp};
use super::windows::{self as ring_windows, Window as RingWindow};
use crate::media_app::imp::{bitmap_pixels, encode_png, file_icon, image_path};
use crate::{log, platform};

/// How many pixels across an icon is asked for: a slot at the top of the
/// wave, on a display at twice the scale, with a little to spare.
const ICON_PIXELS: i32 = 128;

/// The bin's own name in the shell's namespace.
const BIN: &str = "::{645FF040-5081-101B-9F08-00AA002F954E}";

/// The name an app is known by: its program's path, lower-cased.
pub fn app_id(path: &str) -> String {
    path.to_lowercase()
}

/// The app that is always on the ring, at 12 o'clock: Explorer.
pub fn home(lang: &str) -> Home {
    let path = home_path();
    Home { app_id: app_id(&path), path, title: crate::i18n::t(lang, "File Explorer") }
}

pub fn home_id() -> String {
    app_id(&home_path())
}

fn home_path() -> String {
    let root = std::env::var("WINDIR").unwrap_or_else(|_| r"C:\Windows".to_string());
    format!(r"{root}\explorer.exe")
}

/// The bin, in an Explorer window.
pub fn open_bin() {
    let mut command = std::process::Command::new("explorer.exe");
    command.arg("shell:RecycleBinFolder");
    let _ = platform::no_console(&mut command).spawn();
}

/// Once per thread that calls in here: the shell's objects are COM's, and
/// borrowing another thread's input state (`bring_forward`) takes a message
/// queue, which a thread only has once it has asked for a message.
pub fn init_thread() {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let mut msg = MSG::default();
        let _ = PeekMessageW(&mut msg, None, WM_USER, WM_USER, PM_NOREMOVE);
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(std::iter::once(0)).collect()
}

// MARK: The taskbar's apps

/// What the taskbar keeps, left to right.
pub fn pinned() -> Vec<PinnedApp> {
    let Some(appdata) = std::env::var_os("APPDATA") else { return Vec::new() };
    let folder = PathBuf::from(appdata).join(r"Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar");
    let Ok(entries) = std::fs::read_dir(&folder) else { return Vec::new() };
    let mut links: Vec<(String, PathBuf)> = entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x.eq_ignore_ascii_case("lnk")))
        .filter_map(|p| Some((p.file_stem()?.to_string_lossy().to_string(), p)))
        .collect();
    // The folder keeps no order; Explorer's own record of the taskbar names
    // each shortcut, in order.
    let record = taskband();
    links.sort_by_key(|(name, _)| (position(&record, name).unwrap_or(usize::MAX), name.to_lowercase()));
    links
        .into_iter()
        .filter_map(|(label, link)| {
            let target = shortcut_target(&link)?;
            // Opened through the shortcut, which carries the arguments a
            // profile or a web app was pinned with.
            Some(PinnedApp { app_id: Some(app_id(&target)), path: link.to_string_lossy().to_string(), label })
        })
        .collect()
}

/// Explorer's record of what is pinned: a blob that holds each shortcut's
/// file name, in the taskbar's order. Empty when it cannot be read.
fn taskband() -> Vec<u8> {
    let key = wide(r"Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband");
    let value = wide("Favorites");
    let mut size = 0u32;
    unsafe {
        let sized = RegGetValueW(
            HKEY_CURRENT_USER,
            PCWSTR(key.as_ptr()),
            PCWSTR(value.as_ptr()),
            RRF_RT_REG_BINARY,
            None,
            None,
            Some(&mut size),
        );
        if sized.is_err() || size == 0 || size > 4 * 1024 * 1024 {
            return Vec::new();
        }
        let mut blob = vec![0u8; size as usize];
        let read = RegGetValueW(
            HKEY_CURRENT_USER,
            PCWSTR(key.as_ptr()),
            PCWSTR(value.as_ptr()),
            RRF_RT_REG_BINARY,
            None,
            Some(blob.as_mut_ptr().cast()),
            Some(&mut size),
        );
        if read.is_err() {
            return Vec::new();
        }
        blob.truncate(size as usize);
        blob
    }
}

/// Where a shortcut's name first appears in the record, as UTF-16.
fn position(record: &[u8], name: &str) -> Option<usize> {
    let needle: Vec<u8> = format!("{name}.lnk").encode_utf16().flat_map(u16::to_le_bytes).collect();
    if needle.is_empty() || record.len() < needle.len() {
        return None;
    }
    record.windows(needle.len()).position(|w| w == needle.as_slice())
}

/// What was read from a file, kept for as long as the file has not changed:
/// a shortcut's target, a program's name for itself. Both are asked for every
/// time the ring opens.
static READ: Mutex<Option<HashMap<(String, u64), Option<String>>>> = Mutex::new(None);

fn kept(kind: &str, path: &str, read: impl FnOnce() -> Option<String>) -> Option<String> {
    let changed = std::fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let key = (format!("{kind}|{path}"), changed);
    if let Ok(guard) = READ.lock() {
        if let Some(known) = guard.as_ref().and_then(|m| m.get(&key)) {
            return known.clone();
        }
    }
    let value = read();
    if let Ok(mut guard) = READ.lock() {
        guard.get_or_insert_with(HashMap::new).insert(key, value.clone());
    }
    value
}

/// The program a shortcut points at.
fn shortcut_target(link: &std::path::Path) -> Option<String> {
    let path = link.to_string_lossy().to_string();
    kept("target", &path, || read_shortcut_target(link))
}

fn read_shortcut_target(link: &std::path::Path) -> Option<String> {
    unsafe {
        let shell: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER).ok()?;
        let file: IPersistFile = shell.cast().ok()?;
        file.Load(&HSTRING::from(link.as_os_str()), STGM_READ).ok()?;
        let mut buffer = [0u16; 1024];
        shell.GetPath(&mut buffer, std::ptr::null_mut(), 0).ok()?;
        let len = buffer.iter().position(|c| *c == 0).unwrap_or(buffer.len());
        let target = String::from_utf16_lossy(&buffer[..len]);
        (!target.is_empty()).then_some(target)
    }
}

// MARK: The running apps

/// A window an app could be brought forward by.
#[derive(Clone)]
struct Seen {
    hwnd: isize,
    pid: u32,
    title: String,
    class: String,
}

/// The windows each app had when it was last listed, front to back: what
/// bringing it forward acts on.
static WINDOWS: Mutex<Option<HashMap<String, Vec<isize>>>> = Mutex::new(None);

/// The same windows as the ring counts and fans them out: with their titles,
/// those on screen front to back and then the minimised ones, as the Mac
/// lists an app's windows.
static LISTED: Mutex<Option<HashMap<String, Vec<RingWindow>>>> = Mutex::new(None);

unsafe extern "system" fn collect(hwnd: HWND, data: LPARAM) -> BOOL {
    let seen = &mut *(data.0 as *mut Vec<Seen>);
    if !IsWindowVisible(hwnd).as_bool() {
        return true.into();
    }
    if GetWindow(hwnd, GW_OWNER).map(|o| !o.is_invalid()).unwrap_or(false) {
        return true.into();
    }
    if GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW.0 as isize != 0 {
        return true.into();
    }
    // On another virtual desktop, or a Store app that is suspended: there,
    // but not to be seen.
    let mut cloaked = 0u32;
    let _ = DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), 4);
    if cloaked != 0 {
        return true.into();
    }
    let len = GetWindowTextLengthW(hwnd);
    if len <= 0 {
        return true.into();
    }
    let mut text = vec![0u16; len as usize + 1];
    let got = GetWindowTextW(hwnd, &mut text).max(0) as usize;
    let mut class = [0u16; 128];
    let n = GetClassNameW(hwnd, &mut class).max(0) as usize;
    let mut pid = 0u32;
    GetWindowThreadProcessId(hwnd, Some(&mut pid));
    seen.push(Seen {
        hwnd: hwnd.0 as isize,
        pid,
        title: String::from_utf16_lossy(&text[..got]),
        class: String::from_utf16_lossy(&class[..n]),
    });
    true.into()
}

/// Every window that stands for an app, front to back.
fn app_windows() -> Vec<Seen> {
    let mut seen: Vec<Seen> = Vec::new();
    unsafe {
        let _ = EnumWindows(Some(collect), LPARAM(&mut seen as *mut Vec<Seen> as isize));
    }
    let own = unsafe { GetCurrentProcessId() };
    // The desktop and the taskbar are Explorer's, and are not apps.
    seen.retain(|w| w.pid != own && !matches!(w.class.as_str(), "Progman" | "WorkerW" | "Shell_TrayWnd" | "Shell_SecondaryTrayWnd"));
    seen
}

/// The app a window stands for: its id, its program's path, and a name.
fn identity(window: &Seen, paths: &mut HashMap<u32, Option<String>>) -> Option<(String, Option<String>, Option<String>)> {
    // A Store app's window belongs to the frame host; its title is the app's.
    if window.class == "ApplicationFrameWindow" {
        return Some((format!("store:{}", window.title.to_lowercase()), None, Some(window.title.clone())));
    }
    let path = paths.entry(window.pid).or_insert_with(|| image_path(window.pid)).clone()?;
    Some((app_id(&path), Some(path), None))
}

/// When a process started, for the order the apps were opened in.
fn started(pid: u32) -> u64 {
    unsafe {
        let Ok(process) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else { return u64::MAX };
        let (mut created, mut exited, mut kernel, mut user) =
            (FILETIME::default(), FILETIME::default(), FILETIME::default(), FILETIME::default());
        let ok = GetProcessTimes(process, &mut created, &mut exited, &mut kernel, &mut user).is_ok();
        let _ = CloseHandle(process);
        if ok {
            ((created.dwHighDateTime as u64) << 32) | created.dwLowDateTime as u64
        } else {
            u64::MAX
        }
    }
}

/// The apps that are running with a window, in the order they were opened.
pub fn running() -> Vec<RunningApp> {
    let windows = app_windows();
    let front = unsafe { GetForegroundWindow() }.0 as isize;
    let mut paths: HashMap<u32, Option<String>> = HashMap::new();
    let mut by_app: HashMap<String, Vec<isize>> = HashMap::new();
    let mut listed: HashMap<String, (Vec<RingWindow>, Vec<RingWindow>)> = HashMap::new();
    let mut apps: Vec<(u64, RunningApp)> = Vec::new();
    for window in &windows {
        let Some((id, path, name)) = identity(window, &mut paths) else { continue };
        let handles = by_app.entry(id.clone()).or_default();
        handles.push(window.hwnd);
        let minimized = unsafe { IsIconic(HWND(window.hwnd as *mut core::ffi::c_void)) }.as_bool();
        let ring = RingWindow {
            id: format!("w{}", window.hwnd),
            title: window.title.clone(),
            minimized,
            handle: window.hwnd as u64,
        };
        let (shown, folded) = listed.entry(id.clone()).or_default();
        if minimized { folded.push(ring) } else { shown.push(ring) }
        let active = window.hwnd == front;
        if let Some((_, app)) = apps.iter_mut().find(|(_, a)| a.app_id == id) {
            app.is_active |= active;
            continue;
        }
        let title = name
            .or_else(|| path.as_deref().and_then(description))
            .or_else(|| path.as_deref().and_then(stem))
            .unwrap_or_else(|| window.title.clone());
        apps.push((started(window.pid), RunningApp { app_id: id, path, title, is_active: active, is_hidden: false }));
    }
    if let Ok(mut guard) = WINDOWS.lock() {
        *guard = Some(by_app);
    }
    if let Ok(mut guard) = LISTED.lock() {
        *guard = Some(listed.into_iter().map(|(id, (mut shown, folded))| {
            shown.extend(folded);
            (id, shown)
        }).collect());
    }
    apps.sort_by_key(|(at, _)| *at);
    apps.into_iter().map(|(_, app)| app).collect()
}

/// Each app's own badge. Windows lets no program read what another shows
/// on the taskbar — its overlay icons and badges have no reader — so there
/// is none to show (docs/parity).
pub fn notifications() -> HashMap<String, String> {
    HashMap::new()
}

pub fn watch_notifications() {}

/// Each running app's windows, by app id, as `running` last listed them.
pub fn windows() -> HashMap<String, Vec<RingWindow>> {
    LISTED.lock().ok().and_then(|g| g.clone()).unwrap_or_default()
}

/// Brings one window forward, restored if it was minimised.
pub fn raise_window(handle: u64) {
    if !bring_forward(handle as isize) {
        log::line(format!("app ring: window {handle} would not come forward"));
    }
}

/// A picture of a window, twice the size of its tile on the ring, as an
/// image address. None for a minimised window — Windows keeps nothing drawn
/// of one to take — and for one that comes back black, which is a window
/// that would not draw itself for anybody else.
pub fn picture(handle: u64) -> Option<String> {
    use windows::Win32::Foundation::RECT;
    use windows::Win32::Graphics::Dwm::DWMWA_EXTENDED_FRAME_BOUNDS;
    use windows::Win32::Graphics::Gdi::{CreateCompatibleBitmap, CreateCompatibleDC, DeleteDC, GetDC, ReleaseDC, SelectObject};
    use windows::Win32::Storage::Xps::{PrintWindow, PRINT_WINDOW_FLAGS};
    use windows::Win32::UI::WindowsAndMessaging::GetWindowRect;

    let hwnd = HWND(handle as isize as *mut core::ffi::c_void);
    let (outer, visible) = unsafe {
        if IsIconic(hwnd).as_bool() {
            return None;
        }
        let mut outer = RECT::default();
        GetWindowRect(hwnd, &mut outer).ok()?;
        // Without the invisible borders Windows 10 and 11 draw nothing in.
        let mut visible = outer;
        let _ = DwmGetWindowAttribute(
            hwnd,
            DWMWA_EXTENDED_FRAME_BOUNDS,
            (&mut visible as *mut RECT).cast(),
            std::mem::size_of::<RECT>() as u32,
        );
        (outer, visible)
    };
    let (w, h) = (outer.right - outer.left, outer.bottom - outer.top);
    if w < 1 || h < 1 {
        return None;
    }
    let pixels = unsafe {
        let screen = GetDC(None);
        let dc = CreateCompatibleDC(Some(screen));
        let bitmap = CreateCompatibleBitmap(screen, w, h);
        let old = SelectObject(dc, HGDIOBJ(bitmap.0));
        // 2: PW_RENDERFULLCONTENT, which is what draws a browser's or a
        // game's content and not only its frame.
        let drawn = PrintWindow(hwnd, dc, PRINT_WINDOW_FLAGS(2)).as_bool();
        SelectObject(dc, old);
        let _ = DeleteDC(dc);
        ReleaseDC(None, screen);
        let pixels = if drawn { bitmap_pixels(bitmap) } else { None };
        let _ = DeleteObject(HGDIOBJ(bitmap.0));
        pixels
    };
    let (pw, ph, mut bgra) = pixels?;
    for p in bgra.chunks_mut(4) {
        p.swap(0, 2);
        p[3] = 255;
    }
    if bgra.chunks(4).all(|p| p[0] < 6 && p[1] < 6 && p[2] < 6) {
        return None;
    }
    let full = image::RgbaImage::from_raw(pw, ph, bgra)?;
    let left = (visible.left - outer.left).clamp(0, w - 1) as u32;
    let top = (visible.top - outer.top).clamp(0, h - 1) as u32;
    let cw = ((visible.right - visible.left) as u32).min(pw - left).max(1);
    let ch = ((visible.bottom - visible.top) as u32).min(ph - top).max(1);
    let cropped = image::imageops::crop_imm(&full, left, top, cw, ch).to_image();
    let (bw, bh) = (ring_windows::CARD_WIDTH * 2.0, ring_windows::CARD_HEIGHT * 2.0);
    let scale = (bw / cw as f64).min(bh / ch as f64).min(1.0);
    let small = image::imageops::resize(
        &cropped,
        ((cw as f64 * scale).round() as u32).max(1),
        ((ch as f64 * scale).round() as u32).max(1),
        image::imageops::FilterType::Triangle,
    );
    let png = encode_png(small)?;
    Some(format!("data:image/png;base64,{}", crate::claude::base64_for(&png)))
}

/// A program or a shortcut on disk, as the ring would know it: its id, where
/// it is opened from, and its name. For "Add App…" in Settings.
pub fn describe(path: &str) -> Option<(String, String, String)> {
    if path.to_lowercase().ends_with(".lnk") {
        let target = shortcut_target(std::path::Path::new(path))?;
        return Some((app_id(&target), path.to_string(), stem(path)?));
    }
    let title = description(path).or_else(|| stem(path))?;
    Some((app_id(path), path.to_string(), title))
}

fn stem(path: &str) -> Option<String> {
    std::path::Path::new(path).file_stem().map(|s| s.to_string_lossy().to_string())
}

/// What a program calls itself: "Google Chrome" for chrome.exe.
fn description(path: &str) -> Option<String> {
    kept("name", path, || read_description(path))
}

fn read_description(path: &str) -> Option<String> {
    let file = wide(path);
    unsafe {
        let size = GetFileVersionInfoSizeW(PCWSTR(file.as_ptr()), None);
        if size == 0 {
            return None;
        }
        let mut data = vec![0u8; size as usize];
        GetFileVersionInfoW(PCWSTR(file.as_ptr()), None, size, data.as_mut_ptr().cast()).ok()?;
        // The languages it is described in: the first is the one to ask for.
        let mut pointer: *mut core::ffi::c_void = std::ptr::null_mut();
        let mut len = 0u32;
        let ask = wide(r"\VarFileInfo\Translation");
        if !VerQueryValueW(data.as_ptr().cast(), PCWSTR(ask.as_ptr()), &mut pointer, &mut len).as_bool() || len < 4 {
            return None;
        }
        let pair = std::slice::from_raw_parts(pointer as *const u16, 2);
        let ask = wide(&format!(r"\StringFileInfo\{:04x}{:04x}\FileDescription", pair[0], pair[1]));
        if !VerQueryValueW(data.as_ptr().cast(), PCWSTR(ask.as_ptr()), &mut pointer, &mut len).as_bool() || len == 0 {
            return None;
        }
        let text = std::slice::from_raw_parts(pointer as *const u16, len as usize);
        let end = text.iter().position(|c| *c == 0).unwrap_or(text.len());
        let name = String::from_utf16_lossy(&text[..end]).trim().to_string();
        (!name.is_empty()).then_some(name)
    }
}

// MARK: Icons

static ICONS: Mutex<Option<HashMap<String, Option<String>>>> = Mutex::new(None);

/// A file's picture as the shell draws it, as an image address. Kept: an
/// icon is asked for every time the ring opens, and drawing one is not free.
pub fn icon(path: &str) -> Option<String> {
    if let Ok(guard) = ICONS.lock() {
        if let Some(known) = guard.as_ref().and_then(|icons| icons.get(path)) {
            return known.clone();
        }
    }
    let png = shell_image(path).or_else(|| file_icon(path));
    let address = png.map(|png| format!("data:image/png;base64,{}", crate::claude::base64_for(&png)));
    if let Ok(mut guard) = ICONS.lock() {
        guard.get_or_insert_with(HashMap::new).insert(path.to_string(), address.clone());
    }
    address
}

/// A running program's icon is its file's (`icon`): its windows have none of
/// their own to fall back on.
pub fn window_icon(_id: &str) -> Option<String> {
    None
}

/// The bin's icon, full or empty as it stands: kept for a few seconds only,
/// for that reason.
pub fn bin_icon() -> Option<String> {
    static BIN_ICON: Mutex<Option<(std::time::Instant, Option<String>)>> = Mutex::new(None);
    if let Ok(guard) = BIN_ICON.lock() {
        if let Some((at, known)) = guard.as_ref() {
            if at.elapsed().as_secs() < 10 {
                return known.clone();
            }
        }
    }
    let address = shell_image(BIN).map(|png| format!("data:image/png;base64,{}", crate::claude::base64_for(&png)));
    if let Ok(mut guard) = BIN_ICON.lock() {
        *guard = Some((std::time::Instant::now(), address.clone()));
    }
    address
}

/// Notchy's own icon.
pub fn own_icon() -> Option<String> {
    icon(&std::env::current_exe().ok()?.to_string_lossy())
}

/// The shell's picture for a path or a name in its namespace, at
/// `ICON_PIXELS`, as PNG.
fn shell_image(name: &str) -> Option<Vec<u8>> {
    unsafe {
        let factory: IShellItemImageFactory = SHCreateItemFromParsingName(&HSTRING::from(name), None).ok()?;
        let bitmap = factory.GetImage(SIZE { cx: ICON_PIXELS, cy: ICON_PIXELS }, SIIGBF_ICONONLY).ok()?;
        let pixels = bitmap_pixels(bitmap);
        let _ = DeleteObject(HGDIOBJ(bitmap.0));
        let (w, h, mut bgra) = pixels?;
        // The shell's bitmaps have their colours already multiplied by their
        // alpha; a PNG wants them plain.
        for p in bgra.chunks_mut(4) {
            let a = p[3] as u32;
            if a != 0 && a != 255 {
                for c in &mut p[..3] {
                    *c = ((*c as u32 * 255 + a / 2) / a).min(255) as u8;
                }
            }
            p.swap(0, 2);
        }
        if bgra.chunks(4).all(|p| p[3] == 0) {
            return None;
        }
        encode_png(image::RgbaImage::from_raw(w, h, bgra)?)
    }
}

// MARK: Bringing an app forward

/// Gives a window the foreground, restoring it first if it is minimised.
///
/// Windows refuses the foreground to a process that does not have it and was
/// not the last to be given input — and the click that chose the app went to
/// the hook, not to a window of ours. So, in turn: ask; ask again while
/// borrowing the foreground thread's input state, which is what lets it
/// through; and last, switch the way Alt+Tab does. What counts is where the
/// foreground is afterwards, not what each call answered.
fn bring_forward(hwnd: isize) -> bool {
    let window = HWND(hwnd as *mut core::ffi::c_void);
    let is_front = || unsafe { GetForegroundWindow() }.0 as isize == hwnd;
    unsafe {
        if IsIconic(window).as_bool() {
            let _ = ShowWindow(window, SW_RESTORE);
        }
        let _ = SetForegroundWindow(window);
        if is_front() {
            return true;
        }
        let front = GetWindowThreadProcessId(GetForegroundWindow(), None);
        let me = GetCurrentThreadId();
        if front != 0 && front != me && AttachThreadInput(me, front, true).as_bool() {
            let _ = SetForegroundWindow(window);
            let _ = BringWindowToTop(window);
            let _ = AttachThreadInput(me, front, false);
            if is_front() {
                return true;
            }
        }
        SwitchToThisWindow(window, true);
    }
    // The switch is asked for, not done: give it a moment before believing it.
    for _ in 0..10 {
        if is_front() {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    false
}

/// Brings an app forward by its front window, or starts it when it has none.
/// An app that is open and will not come forward is left where it is: a
/// second copy of it is nobody's idea of "bring it forward".
pub fn activate(id: &str, path: Option<&str>) {
    let window = WINDOWS.lock().ok().and_then(|g| g.as_ref().and_then(|w| w.get(id).and_then(|h| h.first().copied())));
    if let Some(hwnd) = window {
        if !bring_forward(hwnd) {
            log::line(format!("app ring: {id} would not come forward"));
        }
        return;
    }
    match path {
        Some(path) => open(path),
        None => log::line(format!("app ring: nothing to open for {id}")),
    }
}

/// An app's windows, as they were when the ring last listed them.
fn windows_of(id: &str) -> Vec<isize> {
    WINDOWS.lock().ok().and_then(|g| g.as_ref().and_then(|w| w.get(id).cloned())).unwrap_or_default()
}

/// Puts an app's windows away — the taskbar's own "minimize", which is what
/// hiding an app is here.
pub fn minimize(id: &str) {
    for hwnd in windows_of(id) {
        unsafe {
            let _ = ShowWindow(HWND(hwnd as *mut core::ffi::c_void), SW_MINIMIZE);
        }
    }
}

/// Asks an app to close, a window at a time, the way its own X does: it may
/// still ask about what is unsaved.
pub fn quit(id: &str) {
    for hwnd in windows_of(id) {
        unsafe {
            let _ = PostMessageW(Some(HWND(hwnd as *mut core::ffi::c_void)), WM_CLOSE, WPARAM(0), LPARAM(0));
        }
    }
}

/// Explorer, with the file selected.
pub fn reveal(path: &str) {
    let mut command = std::process::Command::new("explorer.exe");
    command.arg(format!("/select,{path}"));
    let _ = platform::no_console(&mut command).spawn();
}

/// The app whose window is under a point of the screen, by its id: what a
/// click there would go to. None for the desktop, the taskbar, or a window
/// whose program cannot be asked about.
pub fn app_under(x: i32, y: i32) -> Option<String> {
    unsafe {
        let window = WindowFromPoint(POINT { x, y });
        if window.is_invalid() {
            return None;
        }
        let root = GetAncestor(window, GA_ROOT);
        let mut pid = 0u32;
        GetWindowThreadProcessId(if root.is_invalid() { window } else { root }, Some(&mut pid));
        if pid == 0 {
            return None;
        }
        image_path(pid).map(|path| app_id(&path))
    }
}

/// Opens a program or a shortcut the way a double click does.
fn open(path: &str) {
    if path.to_lowercase().ends_with(".lnk") {
        // A shortcut is the shell's to follow: its arguments, its folder.
        let mut command = std::process::Command::new("explorer.exe");
        command.arg(path);
        let _ = platform::no_console(&mut command).spawn();
    } else {
        platform::open_application(std::path::Path::new(path));
    }
}

/// The app that was in front before the one that is: the first window, front
/// to back, that belongs to another app.
pub fn previous_app() {
    let windows = app_windows();
    let mut paths: HashMap<u32, Option<String>> = HashMap::new();
    let front = unsafe { GetForegroundWindow() }.0 as isize;
    let front_app = windows.iter().find(|w| w.hwnd == front).and_then(|w| identity(w, &mut paths)).map(|i| i.0);
    for window in &windows {
        let Some((id, _, _)) = identity(window, &mut paths) else { continue };
        if Some(&id) != front_app.as_ref() && window.hwnd != front {
            bring_forward(window.hwnd);
            return;
        }
    }
}
