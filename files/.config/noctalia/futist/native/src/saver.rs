//! The screensaver: full screen over everything until a key, click, scroll or real mouse movement.
use crate::audio::Audio;
use crate::bus::Bus;
use crate::conf::{host_label, saver_pid, Mode, Palette};
use crate::hypr::monitor_on;
use crate::log;
use crate::panel::FRAME_S;
use crate::player::{Player, Rules};
use crate::render::{Canvas, Renderer};
use crate::standby::{frame, renderer, Ledger, GRID};
use crate::sys::{background, catch_signals, clock, epoch, now, read_signals, setup_locale, theme_mode};
use crate::wl::{Input, Kind, Window};

const TAG: &str = "futist-screensaver";
/// Ignore input this long after appearing (cursor settle, key release).
const GRACE_S: f64 = 1.0;
/// The mouse must move this many pixels to dismiss.
const MOVE_PX: f64 = 14.0;

pub fn rules() -> Rules {
    Rules { switch_loops: 3, gap: 0.0, kick: 0.0, start_rate: 0.8 }
}

pub fn draw(r: &mut Renderer, p: &Player, host: &str, track: Option<&str>, idle_base: f64, t: f64, out: &mut Canvas) {
    let l = Ledger {
        fig: p.fig(), subject: p.title(), frame: p.frame(), frames: p.frames(), energy: p.energy, rate: p.rate, loops: p.loops,
        quiet: p.quiet(), pulse: p.pulse, bars: &p.bars, track, idle_s: (idle_base + t) as u64, clock: &clock(epoch()), t,
        fade: (t / 1.5).min(1.0), host,
    };
    if let Err(e) = frame(r, &p.shot(), &l, out) {
        log!(TAG, "drawing: {e}");
    }
}

/// Exists while the screensaver runs, holding its process id (futist-screensaver stop uses it).
struct PidFile;

impl PidFile {
    fn take() -> Result<Option<Self>, String> {
        let old = std::fs::read_to_string(saver_pid()).ok().and_then(|s| s.trim().parse::<i32>().ok());
        if old.is_some_and(|pid| pid > 0 && unsafe { libc::kill(pid, 0) } == 0) {
            return Ok(None);
        }
        std::fs::write(saver_pid(), std::process::id().to_string()).map_err(|e| format!("{}: {e}", saver_pid().display()))?;
        Ok(Some(PidFile))
    }
}

impl Drop for PidFile {
    fn drop(&mut self) {
        if std::fs::read_to_string(saver_pid()).is_ok_and(|s| s.trim() == std::process::id().to_string()) {
            let _ = std::fs::remove_file(saver_pid());
        }
    }
}

struct State {
    track: Option<String>,
    on: bool,
    mode: Option<Mode>,
}

pub fn run() -> Result<(), String> {
    let signals = catch_signals(&[libc::SIGTERM, libc::SIGINT]);
    let Some(_pid) = PidFile::take()? else {
        log!(TAG, "already running");
        return Ok(());
    };
    setup_locale();
    let host = host_label();
    let idle_base = std::env::var("FUTIST_IDLE_BASE").ok().and_then(|s| s.parse().ok()).unwrap_or(600.0); // idle before we started
    let mut mode = theme_mode().unwrap_or(Mode::Dark);
    let mut r = renderer(mode)?;
    let mut player = Player::new(TAG, GRID, rules());
    let mut win = Window::open(Kind::Full, TAG)?;
    let mut audio = Audio::new();
    let (mut track, mut on) = (None, true);
    let mut state = None;
    let mut home: Option<(f64, f64)> = None;
    let t0 = now();
    let (mut last, mut next_frame, mut next_poll) = (t0, t0, t0);

    loop {
        let until = if on && win.size().is_some() { next_poll.min(next_frame) } else { next_poll };
        win.wait([Some(signals), audio.fd()], until)?;
        if !read_signals(signals).is_empty() {
            return Ok(());
        }
        for i in win.take_input() {
            let settled = now() - t0 > GRACE_S;
            let why = match i {
                Input::Key => "key",
                Input::Click => "click",
                Input::Scroll => "scroll",
                Input::Motion(x, y) => match home {
                    Some((hx, hy)) if settled => {
                        if (x - hx).hypot(y - hy) <= MOVE_PX {
                            continue;
                        }
                        "mouse"
                    }
                    _ => {
                        home = Some((x, y));
                        continue;
                    }
                },
            };
            if settled {
                log!(TAG, "dismissed by {why}");
                return Ok(());
            }
        }
        audio.update();

        let t = now();
        if t >= next_poll {
            next_poll = t + 3.0;
            if state.is_none() {
                state = Some(background(|| State { track: Bus::open().and_then(|b| b.now_playing()), on: monitor_on(), mode: theme_mode() }));
            }
        }
        if let Some(s) = state.as_ref().and_then(|s| s.try_recv().ok()) {
            state = None;
            if s.on && !on {
                (last, next_frame) = (t, t);
            }
            (track, on) = (s.track, s.on);
            if let Some(m) = s.mode.filter(|m| *m != mode) {
                match Palette::load(m) {
                    Ok(p) => (r.pal, mode) = (p, m),
                    Err(e) => log!(TAG, "{e}"),
                }
            }
        }
        if on && win.size().is_some() && t >= next_frame {
            next_frame = if t - next_frame > FRAME_S { t + FRAME_S } else { next_frame + FRAME_S };
            player.advance((t - last).min(0.2), &audio.levels);
            last = t;
            win.draw(|out| draw(&mut r, &player, &host, track.as_deref(), idle_base, t - t0, out))?;
        }
    }
}
