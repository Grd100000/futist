//! The part of systemd's sd-bus library Futist uses.
use std::ffi::{c_char, c_int, c_void, CStr};
use std::os::fd::RawFd;
use std::ptr::{null, null_mut};

pub type Handler = unsafe extern "C" fn(*mut c_void, *mut c_void, *mut c_void) -> c_int;

#[repr(C)]
struct BusError {
    name: *const c_char,
    message: *const c_char,
    need_free: c_int,
}

#[link(name = "systemd")]
unsafe extern "C" {
    fn sd_bus_open_user(bus: *mut *mut c_void) -> c_int;
    fn sd_bus_open_system(bus: *mut *mut c_void) -> c_int;
    fn sd_bus_flush_close_unref(bus: *mut c_void) -> *mut c_void;
    fn sd_bus_flush(bus: *mut c_void) -> c_int;
    fn sd_bus_set_method_call_timeout(bus: *mut c_void, usec: u64) -> c_int;
    fn sd_bus_get_fd(bus: *mut c_void) -> c_int;
    fn sd_bus_process(bus: *mut c_void, m: *mut *mut c_void) -> c_int;
    fn sd_bus_match_signal(bus: *mut c_void, slot: *mut *mut c_void, sender: *const c_char, path: *const c_char,
                           iface: *const c_char, member: *const c_char, cb: Handler, data: *mut c_void) -> c_int;
    fn sd_bus_add_object(bus: *mut c_void, slot: *mut *mut c_void, path: *const c_char, cb: Handler, data: *mut c_void) -> c_int;
    fn sd_bus_call_method(bus: *mut c_void, dest: *const c_char, path: *const c_char, iface: *const c_char, member: *const c_char,
                          err: *mut BusError, reply: *mut *mut c_void, types: *const c_char, ...) -> c_int;
    fn sd_bus_reply_method_return(call: *mut c_void, types: *const c_char, ...) -> c_int;
    fn sd_bus_reply_method_errorf(call: *mut c_void, name: *const c_char, format: *const c_char, ...) -> c_int;
    fn sd_bus_error_free(e: *mut BusError);
    fn sd_bus_message_ref(m: *mut c_void) -> *mut c_void;
    fn sd_bus_message_unref(m: *mut c_void) -> *mut c_void;
    fn sd_bus_message_get_member(m: *mut c_void) -> *const c_char;
    fn sd_bus_message_is_method_call(m: *mut c_void, iface: *const c_char, member: *const c_char) -> c_int;
    fn sd_bus_message_read_basic(m: *mut c_void, kind: c_char, p: *mut c_void) -> c_int;
    fn sd_bus_message_enter_container(m: *mut c_void, kind: c_char, contents: *const c_char) -> c_int;
    fn sd_bus_message_exit_container(m: *mut c_void) -> c_int;
    fn sd_bus_message_peek_type(m: *mut c_void, kind: *mut c_char, contents: *mut *const c_char) -> c_int;
    fn sd_bus_message_skip(m: *mut c_void, types: *const c_char) -> c_int;
}

/// A message we hold a reference to; reading moves its cursor.
pub struct Msg(*mut c_void);

impl Drop for Msg {
    fn drop(&mut self) {
        unsafe { sd_bus_message_unref(self.0) };
    }
}

impl Msg {
    /// # Safety
    /// `m` must be a live message, such as the one a handler is called with.
    pub unsafe fn keep(m: *mut c_void) -> Self {
        Msg(unsafe { sd_bus_message_ref(m) })
    }
    pub fn member(&self) -> String {
        let p = unsafe { sd_bus_message_get_member(self.0) };
        if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() }
    }
    pub fn is_call_to(&self, iface: &CStr) -> bool {
        unsafe { sd_bus_message_is_method_call(self.0, iface.as_ptr(), null()) > 0 }
    }
    pub fn enter(&self, kind: u8, contents: &CStr) -> bool {
        unsafe { sd_bus_message_enter_container(self.0, kind as c_char, contents.as_ptr()) > 0 }
    }
    pub fn exit(&self) {
        unsafe { sd_bus_message_exit_container(self.0) };
    }
    pub fn skip(&self, types: &CStr) -> bool {
        unsafe { sd_bus_message_skip(self.0, types.as_ptr()) >= 0 }
    }
    /// A string ('s') or object path ('o').
    pub fn string(&self, kind: u8) -> Option<String> {
        assert!(matches!(kind, b's' | b'o'));
        let mut p: *const c_char = null();
        let r = unsafe { sd_bus_message_read_basic(self.0, kind as c_char, (&mut p as *mut *const c_char).cast()) };
        (r > 0 && !p.is_null()).then(|| unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned())
    }
    pub fn u32(&self) -> Option<u32> {
        let mut v = 0u32;
        (unsafe { sd_bus_message_read_basic(self.0, b'u' as c_char, (&mut v as *mut u32).cast()) } > 0).then_some(v)
    }
    /// Type inside the variant that comes next.
    pub fn variant(&self) -> Option<&CStr> {
        let (mut k, mut c): (c_char, *const c_char) = (0, null());
        let r = unsafe { sd_bus_message_peek_type(self.0, &mut k, &mut c) };
        (r > 0 && k as u8 == b'v' && !c.is_null()).then(|| unsafe { CStr::from_ptr(c) })
    }
    /// Strings of the next variant (s, o or as); other types are skipped.
    pub fn values(&self) -> Vec<String> {
        let mut out = Vec::new();
        match self.variant().map(CStr::to_bytes) {
            Some(t @ (b"s" | b"o")) => {
                let kind = t[0];
                if self.enter(b'v', if kind == b's' { c"s" } else { c"o" }) {
                    out.extend(self.string(kind));
                    self.exit();
                }
            }
            Some(b"as") => {
                if self.enter(b'v', c"as") {
                    if self.enter(b'a', c"s") {
                        while let Some(s) = self.string(b's') {
                            out.push(s);
                        }
                        self.exit();
                    }
                    self.exit();
                }
            }
            _ => {
                self.skip(c"v");
            }
        }
        out
    }
    /// Walk an a{sv}, handing each key to f, which must consume the value.
    pub fn dict(&self, mut f: impl FnMut(&str)) {
        if self.enter(b'a', c"{sv}") {
            while self.enter(b'e', c"sv") {
                match self.string(b's') {
                    Some(k) => f(&k),
                    None => return,
                }
                self.exit();
            }
            self.exit();
        }
    }

    pub fn reply(&self) {
        unsafe { sd_bus_reply_method_return(self.0, null()) };
    }
    pub fn reply_string(&self, s: &CStr) {
        unsafe { sd_bus_reply_method_return(self.0, c"s".as_ptr(), s.as_ptr()) };
    }
    pub fn reply_u32(&self, v: u32) {
        unsafe { sd_bus_reply_method_return(self.0, c"u".as_ptr(), v) };
    }
    pub fn reply_error(&self, name: &CStr, text: &CStr) {
        unsafe { sd_bus_reply_method_errorf(self.0, name.as_ptr(), c"%s".as_ptr(), text.as_ptr()) };
    }
}

/// Where a method lives.
#[derive(Clone, Copy)]
pub struct Target<'a> {
    pub dest: &'a CStr,
    pub path: &'a CStr,
    pub iface: &'a CStr,
}

pub struct Conn(*mut c_void);

impl Drop for Conn {
    fn drop(&mut self) {
        unsafe { sd_bus_flush_close_unref(self.0) };
    }
}

impl Conn {
    /// The user's session bus, or the system bus. `timeout` is for each call, in seconds.
    pub fn open(system: bool, timeout: f64) -> Option<Self> {
        let mut bus = null_mut();
        let r = unsafe { if system { sd_bus_open_system(&mut bus) } else { sd_bus_open_user(&mut bus) } };
        if r < 0 {
            return None;
        }
        unsafe { sd_bus_set_method_call_timeout(bus, (timeout * 1e6) as u64) };
        Some(Conn(bus))
    }

    pub fn fd(&self) -> RawFd {
        unsafe { sd_bus_get_fd(self.0) }
    }

    /// Run handlers for everything that has arrived; false when the connection is gone.
    pub fn process(&self) -> bool {
        loop {
            match unsafe { sd_bus_process(self.0, null_mut()) } {
                0 => return true,
                r if r < 0 => return false,
                _ => {}
            }
        }
    }

    pub fn flush(&self) {
        unsafe { sd_bus_flush(self.0) };
    }

    /// # Safety
    /// `data` must stay valid, and unmoved, as long as this connection.
    pub unsafe fn on_signal(&self, sender: Option<&CStr>, path: &CStr, iface: &CStr, member: &CStr, cb: Handler, data: *mut c_void) -> bool {
        unsafe {
            sd_bus_match_signal(self.0, null_mut(), sender.map_or(null(), CStr::as_ptr), path.as_ptr(), iface.as_ptr(), member.as_ptr(), cb, data) >= 0
        }
    }

    /// Answer calls to an object of ours.
    /// # Safety
    /// As for on_signal.
    pub unsafe fn serve(&self, path: &CStr, cb: Handler, data: *mut c_void) -> bool {
        unsafe { sd_bus_add_object(self.0, null_mut(), path.as_ptr(), cb, data) >= 0 }
    }

    /// Call a method with string-like arguments (`types`: s and o). Err holds the D-Bus error.
    pub fn call(&self, to: Target, method: &CStr, types: &CStr, args: &[&CStr]) -> Result<Msg, String> {
        assert!(types.count_bytes() == args.len() && args.len() <= 2 && types.to_bytes().iter().all(|t| matches!(t, b's' | b'o')));
        let arg = |i: usize| args.get(i).map_or(null(), |a| a.as_ptr());
        let mut err = BusError { name: null(), message: null(), need_free: 0 };
        let mut reply = null_mut();
        // SAFETY: sd-bus reads as many arguments as there are types, checked above
        let r = unsafe {
            sd_bus_call_method(self.0, to.dest.as_ptr(), to.path.as_ptr(), to.iface.as_ptr(), method.as_ptr(), &mut err, &mut reply,
                               types.as_ptr(), arg(0), arg(1))
        };
        if r >= 0 {
            return Ok(Msg(reply));
        }
        let read = |p: *const c_char| if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() };
        let text = format!("{}: {}", read(err.name), read(err.message));
        unsafe { sd_bus_error_free(&mut err) };
        Err(text)
    }
}
