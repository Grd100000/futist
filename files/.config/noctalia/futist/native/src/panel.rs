//! The desktop portrait: over the wallpaper's FIG. 01 frame, under windows. Pauses while something covers
//! it, changes character on a new track or every few loops, follows Noctalia's colours.
use crate::log;
use crate::audio::Audio;
use crate::bus::Bus;
use crate::clip::Grid;
use crate::conf::{host_label, palette_stamp, saver_pid, Mode, Palette};
use crate::hypr::{covered, Events};
use crate::overlay::{panel, with_cairo, Info};
use crate::player::{Player, Rules};
use crate::render::{Canvas, Renderer, CELL};
use crate::sys::{background, catch_signals, now, read_signals, theme_mode};
use crate::wl::{Kind, Window};

/// Panel place and size on the monitor (PANELS["orb"] in make-wallpapers.py).
pub const AREA: [i64; 4] = [40, 128, 560, 760];
pub const GRID: Grid = Grid { w: AREA[2] as usize / CELL, h: AREA[3] as usize / CELL };
pub const FRAME_S: f64 = 1.0 / 25.0;
const TAG: &str = "futist-portrait";

pub fn draw(r: &mut Renderer, p: &Player, host: &str, out: &mut Canvas) {
    r.render(&p.shot(), out, 0, 0);
    let info = Info {
        fig: p.fig(), subject: p.title(), source: p.source(), frame: p.frame(), frames: p.frames(), energy: p.energy,
        rate: p.rate, loops: p.loops, idle: p.quiet(), pulse: p.pulse, host,
    };
    let (w, h, pal) = (out.w as f64, out.h as f64, r.pal.clone());
    if let Err(e) = with_cairo(out, |cr| panel(cr, w, h, &pal, &info)) {
        log!(TAG, "drawing: {e}");
    }
}

pub fn rules() -> Rules {
    Rules { switch_loops: 4, gap: 6.0, kick: 0.5, start_rate: 1.0 }
}

/// The screensaver covers everything while it runs.
fn saver_running() -> bool {
    std::fs::read_to_string(saver_pid()).ok().and_then(|s| s.trim().parse::<i32>().ok())
        .is_some_and(|pid| pid > 0 && unsafe { libc::kill(pid, 0) } == 0)
}

pub fn run() -> Result<(), String> {
    let signals = catch_signals(&[libc::SIGTERM, libc::SIGINT, libc::SIGUSR1]);
    let monitor = std::env::var("FUTIST_MONITOR").ok().filter(|m| !m.is_empty());
    let host = host_label();
    let mut mode = theme_mode().unwrap_or(Mode::Dark);
    let mut stamp = palette_stamp();
    let mut r = Renderer::new(GRID, mode)?;
    let mut player = Player::new(TAG, GRID, rules());
    let [x, y, w, h] = AREA;
    let mut win = Window::open(Kind::Panel { x: x as i32, y: y as i32, w: w as u32, h: h as u32, monitor: monitor.clone() }, TAG)?;
    let (mut audio, mut events) = (Audio::new(), Events::default());
    let mut bus: Option<Bus> = None;
    let mut track: Option<String> = None;
    let mut theme = None;
    let hidden = || saver_running() || covered(monitor.as_deref(), AREA);
    let mut paused = hidden();
    let (mut last, mut next_frame, mut next_poll, mut polls) = (now(), now(), now(), 0u32);

    loop {
        // paused or not, a new window gets one frame, so something is there when it is uncovered
        let draw_now = win.empty() || (!paused && win.size().is_some());
        let until = if draw_now { next_poll.min(next_frame) } else { next_poll };
        win.wait([Some(signals), audio.fd(), events.fd(), bus.as_ref().map(Bus::fd)], until)?;

        let mut recheck = events.changed();
        let mut recolour = false;
        for s in read_signals(signals) {
            match s {
                libc::SIGUSR1 => recolour = true,
                _ => return Ok(()),
            }
        }
        audio.update();
        if let Some(heard) = bus.as_mut().map(Bus::tracks) {
            match heard {
                None => bus = None,
                Some(list) => for title in list.into_iter().filter_map(|m| m.title.or(m.track_id)) {
                    if track.as_ref() != Some(&title) {
                        if track.is_some() {
                            player.request_switch("track");
                        }
                        track = Some(title);
                    }
                },
            }
        }
        if now() >= next_poll {
            next_poll = now() + 3.0;
            recheck = true;
            recolour |= polls % 4 == 0;
            polls += 1;
            events.connect();
            if bus.is_none() {
                bus = Bus::open();
                if bus.as_mut().is_some_and(|b| !b.watch()) {
                    bus = None;
                }
            }
        }
        if recheck {
            let p = hidden();
            if paused && !p {
                (last, next_frame) = (now(), now());
            }
            paused = p;
        }
        if recolour {
            theme = Some(background(theme_mode));
        }
        if let Some(m) = theme.as_ref().and_then(|t| t.try_recv().ok()) {
            theme = None;
            let (m, s) = (m.unwrap_or(mode), palette_stamp());
            if m != mode || s != stamp {
                match Palette::load(m) {
                    Ok(p) => {
                        (r.pal, mode, stamp) = (p, m, s);
                        log!(TAG, "mode -> {mode:?}");
                    }
                    Err(e) => log!(TAG, "{e}"), // half-written file: tried again at the next poll
                }
            }
        }

        let t = now();
        if (win.empty() || (!paused && win.size().is_some())) && t >= next_frame {
            next_frame = if t - next_frame > FRAME_S { t + FRAME_S } else { next_frame + FRAME_S };
            player.advance((t - last).min(0.2), &audio.levels);
            last = t;
            win.draw(|out| draw(&mut r, &player, &host, out))?;
        }
    }
}
