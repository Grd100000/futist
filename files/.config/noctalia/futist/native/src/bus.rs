//! What music players say on the session bus (MPRIS), through systemd's sd-bus.
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::os::fd::RawFd;
use std::ptr::{null, null_mut};

type Handler = unsafe extern "C" fn(*mut c_void, *mut c_void, *mut c_void) -> c_int;

#[link(name = "systemd")]
unsafe extern "C" {
    fn sd_bus_open_user(bus: *mut *mut c_void) -> c_int;
    fn sd_bus_flush_close_unref(bus: *mut c_void) -> *mut c_void;
    fn sd_bus_set_method_call_timeout(bus: *mut c_void, usec: u64) -> c_int;
    fn sd_bus_get_fd(bus: *mut c_void) -> c_int;
    fn sd_bus_process(bus: *mut c_void, m: *mut *mut c_void) -> c_int;
    fn sd_bus_match_signal(bus: *mut c_void, slot: *mut *mut c_void, sender: *const c_char, path: *const c_char,
                           iface: *const c_char, member: *const c_char, cb: Handler, data: *mut c_void) -> c_int;
    fn sd_bus_list_names(bus: *mut c_void, acquired: *mut *mut *mut c_char, activatable: *mut *mut *mut c_char) -> c_int;
    fn sd_bus_get_property(bus: *mut c_void, dest: *const c_char, path: *const c_char, iface: *const c_char, member: *const c_char,
                           err: *mut c_void, reply: *mut *mut c_void, kind: *const c_char) -> c_int;
    fn sd_bus_get_property_string(bus: *mut c_void, dest: *const c_char, path: *const c_char, iface: *const c_char,
                                  member: *const c_char, err: *mut c_void, ret: *mut *mut c_char) -> c_int;
    fn sd_bus_message_unref(m: *mut c_void) -> *mut c_void;
    fn sd_bus_message_read_basic(m: *mut c_void, kind: c_char, p: *mut c_void) -> c_int;
    fn sd_bus_message_enter_container(m: *mut c_void, kind: c_char, contents: *const c_char) -> c_int;
    fn sd_bus_message_exit_container(m: *mut c_void) -> c_int;
    fn sd_bus_message_peek_type(m: *mut c_void, kind: *mut c_char, contents: *mut *const c_char) -> c_int;
    fn sd_bus_message_skip(m: *mut c_void, types: *const c_char) -> c_int;
}

const PATH: &CStr = c"/org/mpris/MediaPlayer2";
const PLAYER: &CStr = c"org.mpris.MediaPlayer2.Player";

#[derive(Default, Debug, PartialEq)]
pub struct Meta {
    pub title: Option<String>,
    pub track_id: Option<String>,
    pub artists: Vec<String>,
}

/// Cursor over a message; every call moves it, the message outlives it.
struct Msg(*mut c_void);

impl Msg {
    fn enter(&self, kind: u8, contents: &CStr) -> bool {
        unsafe { sd_bus_message_enter_container(self.0, kind as c_char, contents.as_ptr()) > 0 }
    }
    fn exit(&self) {
        unsafe { sd_bus_message_exit_container(self.0) };
    }
    fn skip(&self, types: &CStr) -> bool {
        unsafe { sd_bus_message_skip(self.0, types.as_ptr()) >= 0 }
    }
    /// A string or object path.
    fn string(&self, kind: u8) -> Option<String> {
        let mut p: *const c_char = null();
        let r = unsafe { sd_bus_message_read_basic(self.0, kind as c_char, (&mut p as *mut *const c_char).cast()) };
        (r > 0 && !p.is_null()).then(|| unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned())
    }
    /// Type inside the variant that comes next.
    fn variant(&self) -> Option<&CStr> {
        let (mut k, mut c): (c_char, *const c_char) = (0, null());
        let r = unsafe { sd_bus_message_peek_type(self.0, &mut k, &mut c) };
        (r > 0 && k as u8 == b'v' && !c.is_null()).then(|| unsafe { CStr::from_ptr(c) })
    }
    /// Strings of the next variant (s, o or as); other types are skipped.
    fn values(&self) -> Vec<String> {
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
    fn dict(&self, mut f: impl FnMut(&str)) {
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
    fn metadata(&self) -> Meta {
        let mut m = Meta::default();
        self.dict(|key| {
            let v = self.values();
            match key {
                "xesam:title" => m.title = v.into_iter().next().filter(|s| !s.is_empty()),
                "mpris:trackid" => m.track_id = v.into_iter().next().filter(|s| !s.is_empty()),
                "xesam:artist" => m.artists = v,
                _ => {}
            }
        });
        m
    }
}

pub struct Bus {
    bus: *mut c_void,
    /// Track names from player announcements, newest last. Boxed: the handler keeps its address.
    #[allow(clippy::box_collection)]
    heard: Box<Vec<Meta>>,
}

unsafe extern "C" fn on_change(m: *mut c_void, data: *mut c_void, _err: *mut c_void) -> c_int {
    let (m, heard) = (Msg(m), unsafe { &mut *data.cast::<Vec<Meta>>() });
    if m.string(b's').as_deref().map(str::as_bytes) == Some(PLAYER.to_bytes()) {
        m.dict(|key| {
            if key == "Metadata" && m.enter(b'v', c"a{sv}") {
                heard.push(m.metadata());
                m.exit();
            } else {
                m.skip(c"v");
            }
        });
    }
    0
}

impl Bus {
    pub fn open() -> Option<Self> {
        let mut bus = null_mut();
        if unsafe { sd_bus_open_user(&mut bus) } < 0 {
            return None;
        }
        unsafe { sd_bus_set_method_call_timeout(bus, 500_000) };
        Some(Bus { bus, heard: Box::default() })
    }

    /// Listen for track changes; they arrive through `tracks`.
    pub fn watch(&mut self) -> bool {
        let data: *mut Vec<Meta> = &mut *self.heard;
        unsafe {
            sd_bus_match_signal(self.bus, null_mut(), null(), PATH.as_ptr(), c"org.freedesktop.DBus.Properties".as_ptr(),
                                c"PropertiesChanged".as_ptr(), on_change, data.cast()) >= 0
        }
    }

    pub fn fd(&self) -> RawFd {
        unsafe { sd_bus_get_fd(self.bus) }
    }

    /// Track announcements since the last call; None when the connection is gone.
    pub fn tracks(&mut self) -> Option<Vec<Meta>> {
        loop {
            match unsafe { sd_bus_process(self.bus, null_mut()) } {
                0 => return Some(std::mem::take(&mut *self.heard)),
                r if r < 0 => return None,
                _ => {}
            }
        }
    }

    /// "Artist — Title" of a playing player.
    pub fn now_playing(&self) -> Option<String> {
        self.players().iter().find_map(|name| {
            if self.status(name)? != "Playing" {
                return None;
            }
            let mut reply = null_mut();
            let r = unsafe {
                sd_bus_get_property(self.bus, name.as_ptr(), PATH.as_ptr(), PLAYER.as_ptr(), c"Metadata".as_ptr(),
                                    null_mut(), &mut reply, c"a{sv}".as_ptr())
            };
            if r < 0 {
                return None;
            }
            let m = Msg(reply).metadata();
            unsafe { sd_bus_message_unref(reply) };
            let title = m.title.unwrap_or_default();
            let artist = m.artists.join(", ");
            if artist.is_empty() { Some(title).filter(|t| !t.is_empty()) } else { Some(format!("{artist} — {title}")) }
        })
    }

    fn players(&self) -> Vec<CString> {
        let mut list: *mut *mut c_char = null_mut();
        let mut out = Vec::new();
        if unsafe { sd_bus_list_names(self.bus, &mut list, null_mut()) } < 0 || list.is_null() {
            return out;
        }
        // SAFETY: sd-bus returns a null-terminated list we own; every string and the list itself get freed
        unsafe {
            let mut p = list;
            while !(*p).is_null() {
                let name = CStr::from_ptr(*p);
                if name.to_bytes().starts_with(b"org.mpris.MediaPlayer2.") {
                    out.push(name.to_owned());
                }
                libc::free((*p).cast());
                p = p.add(1);
            }
            libc::free(list.cast());
        }
        out
    }

    fn status(&self, name: &CStr) -> Option<String> {
        let mut s = null_mut();
        let r = unsafe {
            sd_bus_get_property_string(self.bus, name.as_ptr(), PATH.as_ptr(), PLAYER.as_ptr(), c"PlaybackStatus".as_ptr(),
                                       null_mut(), &mut s)
        };
        if r < 0 || s.is_null() {
            return None;
        }
        let out = unsafe { CStr::from_ptr(s) }.to_string_lossy().into_owned();
        unsafe { libc::free(s.cast()) };
        Some(out)
    }
}

impl Drop for Bus {
    fn drop(&mut self) {
        unsafe { sd_bus_flush_close_unref(self.bus) };
    }
}
