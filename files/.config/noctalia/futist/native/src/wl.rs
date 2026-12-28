//! One layer-shell window drawn from shared memory: the desktop panel or the full-screen screensaver.
use crate::render::Canvas;
use crate::sys::now;
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd, RawFd};
use wayland_client::globals::{registry_queue_init, GlobalList, GlobalListContents};
use wayland_client::protocol::{
    wl_buffer::{self, WlBuffer}, wl_compositor::WlCompositor, wl_keyboard::{self, WlKeyboard}, wl_output::{self, WlOutput},
    wl_pointer::{self, WlPointer}, wl_region::WlRegion, wl_registry::{self, WlRegistry}, wl_seat::{self, WlSeat},
    wl_shm::{self, WlShm}, wl_shm_pool::WlShmPool, wl_surface::WlSurface, wl_touch::{self, WlTouch},
};
use wayland_client::{delegate_noop, Connection, Dispatch, EventQueue, Proxy, QueueHandle, WEnum};
use wayland_protocols_wlr::layer_shell::v1::client::{
    zwlr_layer_shell_v1::{Layer, ZwlrLayerShellV1},
    zwlr_layer_surface_v1::{self, Anchor, KeyboardInteractivity, ZwlrLayerSurfaceV1},
};

pub enum Kind {
    /// On the desktop, under windows, clicks go through it.
    Panel { x: i32, y: i32, w: u32, h: u32, monitor: Option<String> },
    /// Over everything on the whole monitor, takes the keyboard, hides the cursor.
    Full,
}

#[derive(Debug)]
pub enum Input {
    Key,
    Click,
    Scroll,
    Motion(f64, f64),
}

struct Output {
    id: u32,
    proxy: WlOutput,
    name: Option<String>,
}

/// Two frames in one memory file: one on screen, one to draw into.
struct Buffers {
    map: *mut u8,
    frame: usize,
    size: (usize, usize),
    bufs: [WlBuffer; 2],
    busy: [bool; 2],
    pool: WlShmPool,
}

impl Drop for Buffers {
    fn drop(&mut self) {
        self.bufs.iter().for_each(|b| b.destroy());
        self.pool.destroy();
        unsafe { libc::munmap(self.map.cast(), self.frame * 2) };
    }
}

struct Ui {
    kind: Kind,
    namespace: &'static str,
    outputs: Vec<Output>,
    surface: Option<(WlSurface, ZwlrLayerSurfaceV1)>,
    size: Option<(usize, usize)>,
    buffers: Option<Buffers>,
    pointer: Option<WlPointer>,
    keyboard: Option<WlKeyboard>,
    touch: Option<WlTouch>,
    input: Vec<Input>,
    reopen_at: f64,
    /// Has this surface had a frame yet?
    shown: bool,
}

pub struct Window {
    conn: Connection,
    queue: EventQueue<Ui>,
    compositor: WlCompositor,
    shm: WlShm,
    shell: ZwlrLayerShellV1,
    _globals: GlobalList,
    ui: Ui,
}

impl Window {
    pub fn open(kind: Kind, namespace: &'static str) -> Result<Self, String> {
        let conn = Connection::connect_to_env().map_err(|e| format!("wayland: {e}"))?;
        let (globals, mut queue) = registry_queue_init::<Ui>(&conn).map_err(|e| format!("wayland: {e}"))?;
        let qh = queue.handle();
        let bind = |e: wayland_client::globals::BindError| format!("wayland: {e}");
        let compositor = globals.bind(&qh, 4..=6, ()).map_err(bind)?;
        let shm = globals.bind(&qh, 1..=1, ()).map_err(bind)?;
        let shell = globals.bind(&qh, 1..=4, ()).map_err(bind)?;
        let mut ui = Ui {
            kind, namespace, outputs: Vec::new(), surface: None, size: None, buffers: None, pointer: None, keyboard: None,
            touch: None, input: Vec::new(), reopen_at: 0.0, shown: false,
        };
        for g in globals.contents().clone_list() {
            if g.interface == WlOutput::interface().name {
                ui.add_output(globals.registry(), g.name, g.version, &qh);
            }
        }
        if matches!(ui.kind, Kind::Full) {
            let _: Option<WlSeat> = globals.bind(&qh, 1..=5, ()).ok();
        }
        queue.roundtrip(&mut ui).map_err(|e| format!("wayland: {e}"))?;
        let mut w = Window { conn, queue, compositor, shm, shell, _globals: globals, ui };
        w.show();
        Ok(w)
    }

    /// Create the surface when there is a monitor for it; also brings it back after a monitor went away.
    fn show(&mut self) {
        if self.ui.surface.is_some() || self.ui.outputs.is_empty() || now() < self.ui.reopen_at {
            return;
        }
        let qh = self.queue.handle();
        let surface = self.compositor.create_surface(&qh, ());
        let (layer, output) = match &self.ui.kind {
            Kind::Panel { monitor, .. } => (Layer::Bottom, monitor.as_ref().and_then(|m| {
                self.ui.outputs.iter().find(|o| o.name.as_ref() == Some(m)).map(|o| &o.proxy)
            })),
            Kind::Full => (Layer::Overlay, None),
        };
        let ls = self.shell.get_layer_surface(&surface, output, layer, self.ui.namespace.into(), &qh, ());
        ls.set_exclusive_zone(-1); // position from the screen edge, ignore the bar
        match &self.ui.kind {
            Kind::Panel { x, y, w, h, .. } => {
                ls.set_anchor(Anchor::Top | Anchor::Left);
                ls.set_margin(*y, 0, 0, *x);
                ls.set_size(*w, *h);
                let none = self.compositor.create_region(&qh, ());
                surface.set_input_region(Some(&none));
                none.destroy();
            }
            Kind::Full => {
                ls.set_anchor(Anchor::Top | Anchor::Bottom | Anchor::Left | Anchor::Right);
                ls.set_size(0, 0);
                ls.set_keyboard_interactivity(KeyboardInteractivity::Exclusive);
            }
        }
        surface.commit();
        self.ui.surface = Some((surface, ls));
    }

    /// Size once the compositor has placed the window.
    pub fn size(&self) -> Option<(usize, usize)> {
        self.ui.size
    }

    /// Placed, but still without a picture.
    pub fn empty(&self) -> bool {
        self.ui.size.is_some() && !self.ui.shown
    }

    pub fn take_input(&mut self) -> Vec<Input> {
        std::mem::take(&mut self.ui.input)
    }

    /// Draw and show a frame. Skipped (false) while the compositor still holds both buffers.
    pub fn draw(&mut self, f: impl FnOnce(&mut Canvas)) -> Result<bool, String> {
        let (Some((w, h)), true) = (self.ui.size, self.ui.surface.is_some()) else { return Ok(false) };
        if self.ui.buffers.as_ref().is_none_or(|b| b.size != (w, h)) {
            self.ui.buffers = None;
            self.ui.buffers = Some(self.make_buffers(w, h)?);
        }
        let (Some(b), Some((surface, _))) = (self.ui.buffers.as_mut(), &self.ui.surface) else { return Ok(false) };
        let Some(i) = b.busy.iter().position(|busy| !busy) else { return Ok(false) };
        // SAFETY: frame i lies inside the mapping, and the compositor has released it
        let data = unsafe { std::slice::from_raw_parts_mut(b.map.add(i * b.frame), b.frame) };
        f(&mut Canvas { data, w, h });
        surface.attach(Some(&b.bufs[i]), 0, 0);
        surface.damage_buffer(0, 0, w as i32, h as i32);
        surface.commit();
        b.busy[i] = true;
        self.ui.shown = true;
        Ok(true)
    }

    fn make_buffers(&self, w: usize, h: usize) -> Result<Buffers, String> {
        let (frame, qh) = (w * h * 4, self.queue.handle());
        let fail = |what: &str| format!("{what}: {}", std::io::Error::last_os_error());
        let (fd, map) = unsafe {
            let fd = libc::memfd_create(c"futist-visuals".as_ptr(), libc::MFD_CLOEXEC);
            if fd < 0 {
                return Err(fail("memfd"));
            }
            let fd = OwnedFd::from_raw_fd(fd);
            if libc::ftruncate(fd.as_raw_fd(), frame as i64 * 2) != 0 {
                return Err(fail("ftruncate"));
            }
            let map = libc::mmap(std::ptr::null_mut(), frame * 2, libc::PROT_READ | libc::PROT_WRITE, libc::MAP_SHARED, fd.as_raw_fd(), 0);
            if map == libc::MAP_FAILED {
                return Err(fail("mmap"));
            }
            (fd, map)
        };
        let pool = self.shm.create_pool(fd.as_fd(), frame as i32 * 2, &qh, ());
        let bufs = std::array::from_fn(|i| {
            pool.create_buffer((i * frame) as i32, w as i32, h as i32, w as i32 * 4, wl_shm::Format::Xrgb8888, &qh, ())
        });
        Ok(Buffers { map: map.cast(), frame, size: (w, h), bufs, busy: [false; 2], pool })
    }

    /// Sleep until the compositor or one of `fds` has something, or `until` (see sys::now).
    pub fn wait(&mut self, fds: impl IntoIterator<Item = Option<RawFd>>, until: f64) -> Result<(), String> {
        self.show();
        let lost = |e: &dyn std::fmt::Display| format!("wayland connection: {e}");
        self.queue.dispatch_pending(&mut self.ui).map_err(|e| lost(&e))?;
        let flushed = self.queue.flush();
        let guard = self.queue.prepare_read();
        let want = |fd, events| libc::pollfd { fd, events, revents: 0 };
        let full = matches!(&flushed, Err(wayland_client::backend::WaylandError::Io(e)) if e.kind() == std::io::ErrorKind::WouldBlock);
        if let (Err(e), false) = (&flushed, full) {
            return Err(lost(e));
        }
        let mut p = vec![want(self.conn.as_fd().as_raw_fd(), libc::POLLIN | if full { libc::POLLOUT } else { 0 })];
        p.extend(fds.into_iter().flatten().map(|fd| want(fd, libc::POLLIN)));
        let ms = if guard.is_none() { 0 } else { ((until - now()) * 1000.0).ceil().clamp(0.0, 60_000.0) as i32 };
        let n = unsafe { libc::poll(p.as_mut_ptr(), p.len() as libc::nfds_t, ms) };
        if let Some(g) = guard.filter(|_| n > 0 && p[0].revents & !libc::POLLOUT != 0) {
            match g.read() {
                Err(wayland_client::backend::WaylandError::Io(e)) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                Err(e) => return Err(lost(&e)),
                Ok(_) => {}
            }
        }
        self.queue.dispatch_pending(&mut self.ui).map_err(|e| lost(&e))?;
        Ok(())
    }
}

impl Ui {
    fn add_output(&mut self, reg: &WlRegistry, id: u32, version: u32, qh: &QueueHandle<Ui>) {
        let proxy = reg.bind(id, version.min(4), qh, id);
        self.outputs.push(Output { id, proxy, name: None });
    }

    fn close(&mut self) {
        if let Some((surface, ls)) = self.surface.take() {
            ls.destroy();
            surface.destroy();
        }
        (self.size, self.buffers, self.shown) = (None, None, false);
        self.reopen_at = now() + 1.0;
    }
}

impl Dispatch<WlRegistry, GlobalListContents> for Ui {
    fn event(ui: &mut Self, reg: &WlRegistry, e: wl_registry::Event, _: &GlobalListContents, _: &Connection, qh: &QueueHandle<Self>) {
        match e {
            wl_registry::Event::Global { name, interface, version } if interface == WlOutput::interface().name => {
                ui.add_output(reg, name, version, qh);
            }
            wl_registry::Event::GlobalRemove { name } => ui.outputs.retain(|o| {
                if o.id == name && o.proxy.version() >= 3 {
                    o.proxy.release();
                }
                o.id != name
            }),
            _ => {}
        }
    }
}

impl Dispatch<WlOutput, u32> for Ui {
    fn event(ui: &mut Self, _: &WlOutput, e: wl_output::Event, id: &u32, _: &Connection, _: &QueueHandle<Self>) {
        if let wl_output::Event::Name { name } = e {
            if let Some(o) = ui.outputs.iter_mut().find(|o| o.id == *id) {
                o.name = Some(name);
            }
        }
    }
}

impl Dispatch<ZwlrLayerSurfaceV1, ()> for Ui {
    fn event(ui: &mut Self, ls: &ZwlrLayerSurfaceV1, e: zwlr_layer_surface_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if ui.surface.as_ref().is_none_or(|s| s.1 != *ls) {
            return; // an old surface still talking
        }
        match e {
            zwlr_layer_surface_v1::Event::Configure { serial, width, height } => {
                ls.ack_configure(serial);
                ui.size = match ui.kind {
                    Kind::Panel { w, h, .. } => Some((w as usize, h as usize)),
                    Kind::Full if width > 0 && height > 0 => Some((width as usize, height as usize)),
                    Kind::Full => ui.size,
                };
            }
            zwlr_layer_surface_v1::Event::Closed => ui.close(),
            _ => {}
        }
    }
}

impl Dispatch<WlBuffer, ()> for Ui {
    fn event(ui: &mut Self, buf: &WlBuffer, e: wl_buffer::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let (wl_buffer::Event::Release, Some(b)) = (e, ui.buffers.as_mut()) {
            if let Some(i) = b.bufs.iter().position(|x| x == buf) {
                b.busy[i] = false;
            }
        }
    }
}

impl Dispatch<WlSeat, ()> for Ui {
    fn event(ui: &mut Self, seat: &WlSeat, e: wl_seat::Event, _: &(), _: &Connection, qh: &QueueHandle<Self>) {
        if let wl_seat::Event::Capabilities { capabilities: WEnum::Value(c) } = e {
            if c.contains(wl_seat::Capability::Pointer) && ui.pointer.is_none() {
                ui.pointer = Some(seat.get_pointer(qh, ()));
            }
            if c.contains(wl_seat::Capability::Keyboard) && ui.keyboard.is_none() {
                ui.keyboard = Some(seat.get_keyboard(qh, ()));
            }
            if c.contains(wl_seat::Capability::Touch) && ui.touch.is_none() {
                ui.touch = Some(seat.get_touch(qh, ()));
            }
        }
    }
}

impl Dispatch<WlPointer, ()> for Ui {
    fn event(ui: &mut Self, ptr: &WlPointer, e: wl_pointer::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match e {
            wl_pointer::Event::Enter { serial, surface_x, surface_y, .. } => {
                ptr.set_cursor(serial, None, 0, 0);
                ui.input.push(Input::Motion(surface_x, surface_y));
            }
            wl_pointer::Event::Motion { surface_x, surface_y, .. } => ui.input.push(Input::Motion(surface_x, surface_y)),
            wl_pointer::Event::Button { state: WEnum::Value(wl_pointer::ButtonState::Pressed), .. } => ui.input.push(Input::Click),
            wl_pointer::Event::Axis { .. } => ui.input.push(Input::Scroll),
            _ => {}
        }
    }
}

impl Dispatch<WlKeyboard, ()> for Ui {
    fn event(ui: &mut Self, _: &WlKeyboard, e: wl_keyboard::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let wl_keyboard::Event::Key { state: WEnum::Value(wl_keyboard::KeyState::Pressed), .. } = e {
            ui.input.push(Input::Key);
        }
    }
}

impl Dispatch<WlTouch, ()> for Ui {
    fn event(ui: &mut Self, _: &WlTouch, e: wl_touch::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let wl_touch::Event::Down { .. } = e {
            ui.input.push(Input::Click);
        }
    }
}

delegate_noop!(Ui: WlCompositor);
delegate_noop!(Ui: WlRegion);
delegate_noop!(Ui: WlShmPool);
delegate_noop!(Ui: ZwlrLayerShellV1);
delegate_noop!(Ui: ignore WlShm);
delegate_noop!(Ui: ignore WlSurface);
