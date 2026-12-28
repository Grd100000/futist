//! What music players say on the session bus (MPRIS).
use crate::sdbus::{Conn, Msg, Target};
use std::ffi::{c_int, c_void, CStr, CString};
use std::os::fd::RawFd;

const PATH: &CStr = c"/org/mpris/MediaPlayer2";
const PLAYER: &CStr = c"org.mpris.MediaPlayer2.Player";
const PROPS: &CStr = c"org.freedesktop.DBus.Properties";

#[derive(Default, Debug, PartialEq)]
pub struct Meta {
    pub title: Option<String>,
    pub track_id: Option<String>,
    pub artists: Vec<String>,
}

#[derive(Default)]
struct Heard {
    tracks: Vec<Meta>,
    news: bool,
}

pub struct Bus {
    conn: Conn,
    /// Boxed: the handler keeps its address.
    heard: Box<Heard>,
}

fn metadata(m: &Msg) -> Meta {
    let mut meta = Meta::default();
    m.dict(|key| {
        let v = m.values();
        match key {
            "xesam:title" => meta.title = v.into_iter().next().filter(|s| !s.is_empty()),
            "mpris:trackid" => meta.track_id = v.into_iter().next().filter(|s| !s.is_empty()),
            "xesam:artist" => meta.artists = v,
            _ => {}
        }
    });
    meta
}

unsafe extern "C" fn on_change(m: *mut c_void, data: *mut c_void, _err: *mut c_void) -> c_int {
    // SAFETY: sd-bus hands over a live message and the pointer given in Bus::watch
    let (m, heard) = unsafe { (Msg::keep(m), &mut *data.cast::<Heard>()) };
    if m.string(b's').as_deref().map(str::as_bytes) == Some(PLAYER.to_bytes()) {
        heard.news = true;
        m.dict(|key| {
            if key == "Metadata" && m.enter(b'v', c"a{sv}") {
                heard.tracks.push(metadata(&m));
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
        Some(Bus { conn: Conn::open(false, 0.5)?, heard: Box::default() })
    }

    /// Listen for player changes; they arrive through `tracks` and `news`.
    pub fn watch(&mut self) -> bool {
        let data: *mut Heard = &mut *self.heard;
        // SAFETY: the box lives, unmoved, as long as the connection next to it
        unsafe { self.conn.on_signal(None, PATH, PROPS, c"PropertiesChanged", on_change, data.cast()) }
    }

    pub fn fd(&self) -> RawFd {
        self.conn.fd()
    }

    /// Track announcements since the last call; None when the connection is gone.
    pub fn tracks(&mut self) -> Option<Vec<Meta>> {
        self.conn.process().then(|| std::mem::take(&mut self.heard.tracks))
    }

    /// Did any player change since the last call? None when the connection is gone.
    pub fn news(&mut self) -> Option<bool> {
        self.tracks().map(|_| std::mem::take(&mut self.heard.news))
    }

    /// "Artist — Title" of a playing player.
    pub fn now_playing(&self) -> Option<String> {
        self.players()?.iter().find_map(|name| {
            if self.status(name)? != "Playing" {
                return None;
            }
            let m = self.property(name, c"Metadata")?;
            if !m.enter(b'v', c"a{sv}") {
                return None;
            }
            let meta = metadata(&m);
            let title = meta.title.unwrap_or_default();
            let artist = meta.artists.join(", ");
            if artist.is_empty() { Some(title).filter(|t| !t.is_empty()) } else { Some(format!("{artist} — {title}")) }
        })
    }

    /// What every player is doing ("Playing", "Paused", "Stopped"); None if the bus doesn't answer.
    pub fn states(&self) -> Option<Vec<String>> {
        Some(self.players()?.iter().filter_map(|p| self.status(p)).collect())
    }

    fn players(&self) -> Option<Vec<CString>> {
        let bus = Target { dest: c"org.freedesktop.DBus", path: c"/org/freedesktop/DBus", iface: c"org.freedesktop.DBus" };
        let m = self.conn.call(bus, c"ListNames", c"", &[]).ok()?;
        let mut out = Vec::new();
        if m.enter(b'a', c"s") {
            while let Some(s) = m.string(b's') {
                if s.starts_with("org.mpris.MediaPlayer2.") {
                    out.extend(CString::new(s));
                }
            }
        }
        Some(out)
    }

    fn property(&self, player: &CStr, name: &CStr) -> Option<Msg> {
        self.conn.call(Target { dest: player, path: PATH, iface: PROPS }, c"Get", c"ss", &[PLAYER, name]).ok()
    }

    fn status(&self, player: &CStr) -> Option<String> {
        self.property(player, c"PlaybackStatus")?.values().pop()
    }
}
