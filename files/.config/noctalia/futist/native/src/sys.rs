//! Small operating-system helpers: clock, memory, signals, child processes.
use crate::conf::Mode;
use crate::standby::Clock;
use std::ffi::CString;
use std::io::Read;
use std::os::fd::RawFd;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::mpsc::{channel, Receiver};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

/// Print a line for the log; with date and time when it goes to a file (the journal adds its own).
#[macro_export]
macro_rules! log {
    ($tag:expr, $($arg:tt)*) => { println!("{}[{}] {}", $crate::sys::stamp(), $tag, format_args!($($arg)*)) };
}

pub fn stamp() -> String {
    // SAFETY: fstat fills in the zeroed struct
    let mut st = unsafe { std::mem::zeroed::<libc::stat>() };
    let file = unsafe { libc::fstat(1, &mut st) } == 0 && st.st_mode & libc::S_IFMT == libc::S_IFREG;
    if file { strftime("%Y-%m-%d %H:%M:%S ", &local(epoch())) } else { String::new() }
}

/// Seconds since the program started.
pub fn now() -> f64 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_secs_f64()
}

/// Keep clip memory out of glibc's reuse pools, so freeing it gives it back to the system.
pub fn setup_memory() {
    unsafe {
        libc::mallopt(libc::M_MMAP_THRESHOLD, 64 * 1024);
        libc::mallopt(libc::M_ARENA_MAX, 1);
    }
}

pub fn release_memory() {
    unsafe { libc::malloc_trim(0) };
}

/// Use the system's language for day names.
pub fn setup_locale() {
    unsafe { libc::setlocale(libc::LC_TIME, c"".as_ptr()) };
}

fn strftime(fmt: &str, tm: &libc::tm) -> String {
    let fmt = CString::new(fmt).expect("no zero bytes");
    let mut buf = [0u8; 128];
    // SAFETY: strftime writes at most buf.len() bytes and returns how many
    let n = unsafe { libc::strftime(buf.as_mut_ptr().cast(), buf.len(), fmt.as_ptr(), tm) };
    String::from_utf8_lossy(&buf[..n]).into_owned()
}

fn local(epoch: libc::time_t) -> libc::tm {
    // SAFETY: tm is plain numbers, and localtime_r fills it in
    let mut tm = unsafe { std::mem::zeroed::<libc::tm>() };
    unsafe { libc::localtime_r(&epoch, &mut tm) };
    tm
}

pub fn clock(epoch: libc::time_t) -> Clock {
    let tm = local(epoch);
    Clock {
        hhmm: strftime("%H:%M", &tm),
        ss: strftime(":%S", &tm),
        date: format!("{} · W{}", strftime("%A %d.%m.%y", &tm).to_uppercase(), strftime("%V", &tm)),
    }
}

pub fn epoch() -> libc::time_t {
    unsafe { libc::time(std::ptr::null_mut()) }
}

static SIGNAL_PIPE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_signal(sig: libc::c_int) {
    let b = sig as u8;
    unsafe { libc::write(SIGNAL_PIPE.load(Ordering::Relaxed), (&b as *const u8).cast(), 1) };
}

/// Signals arrive as bytes on the returned file descriptor, so the main loop can wait for them.
pub fn catch_signals(signals: &[i32]) -> RawFd {
    let mut fds = [0; 2];
    unsafe {
        assert_eq!(libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK), 0, "pipe");
        SIGNAL_PIPE.store(fds[1], Ordering::Relaxed);
        for s in signals {
            libc::signal(*s, on_signal as extern "C" fn(libc::c_int) as libc::sighandler_t);
        }
    }
    fds[0]
}

pub fn read_signals(fd: RawFd) -> Vec<i32> {
    let mut b = [0u8; 16];
    let n = unsafe { libc::read(fd, b.as_mut_ptr().cast(), b.len()) };
    b[..n.max(0) as usize].iter().map(|s| *s as i32).collect()
}

/// Output of a short command, or None if it fails or takes longer than `secs`.
pub fn output(cmd: &str, args: &[&str], secs: u64) -> Option<String> {
    let mut p = Command::new(cmd).args(args).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    let end = Instant::now() + Duration::from_secs(secs);
    let status = loop {
        match p.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) if Instant::now() < end => std::thread::sleep(Duration::from_millis(5)),
            _ => {
                let _ = p.kill();
                let _ = p.wait();
                return None;
            }
        }
    };
    let mut s = String::new();
    p.stdout.take()?.read_to_string(&mut s).ok()?;
    status.success().then_some(s)
}

/// Start a command and forget about it.
pub fn detach(cmd: &str, args: &[&str]) {
    match Command::new(cmd).args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() {
        Ok(mut child) => drop(background(move || child.wait())), // collects it when it ends
        Err(e) => eprintln!("{cmd}: {e}"),
    }
}

/// Seconds since 1970, as in the shared state files.
pub fn wall() -> f64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}

/// Sleep until one of `fds` has something to read, or `until` (see now).
pub fn wait(fds: impl IntoIterator<Item = Option<RawFd>>, until: f64) {
    let mut p: Vec<libc::pollfd> = fds.into_iter().flatten().map(|fd| libc::pollfd { fd, events: libc::POLLIN, revents: 0 }).collect();
    let ms = ((until - now()) * 1000.0).ceil().clamp(0.0, 60_000.0) as i32;
    unsafe { libc::poll(p.as_mut_ptr(), p.len() as libc::nfds_t, ms) };
}

pub fn theme_mode() -> Option<Mode> {
    match output("noctalia", &["msg", "theme-mode-get"], 2)?.trim() {
        "light" => Some(Mode::Light),
        "dark" => Some(Mode::Dark),
        _ => None,
    }
}

/// Run something slow on its own thread; the result is picked up from the main loop.
pub fn background<T: Send + 'static>(f: impl FnOnce() -> T + Send + 'static) -> Receiver<T> {
    let (tx, rx) = channel();
    let run = std::thread::Builder::new().stack_size(256 * 1024).spawn(move || {
        let _ = tx.send(f());
    });
    if let Err(e) = run {
        eprintln!("[futist-visuals] thread: {e}");
    }
    rx
}
