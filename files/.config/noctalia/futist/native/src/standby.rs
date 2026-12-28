//! The screensaver's full-screen picture: the portrait plus a standby ledger with clock and spectrum.
use crate::clip::Grid;
use crate::conf::Mode;
use crate::overlay::{fill, line, meter, tab_label, text, with_cairo, Draw, Style, SANS_COND};
use crate::render::{Canvas, Renderer, Shot, CELL};

/// Portrait size on screen.
pub const PW: usize = 700;
pub const PH: usize = 950;
pub const GRID: Grid = Grid { w: PW / CELL, h: PH / CELL };
/// Pixels the whole layout wanders, against burn-in.
const DRIFT: f64 = 22.0;

pub struct Clock {
    pub hhmm: String,
    pub ss: String,
    pub date: String,
}

pub struct Ledger<'a> {
    pub fig: usize,
    pub subject: &'a str,
    pub frame: usize,
    pub frames: usize,
    pub energy: f64,
    pub rate: f64,
    pub loops: u32,
    pub quiet: bool,
    pub pulse: f64,
    pub bars: &'a [f64],
    pub track: Option<&'a str>,
    pub idle_s: u64,
    pub clock: &'a Clock,
    /// Seconds since the screensaver appeared, and its fade-in 0..1.
    pub t: f64,
    pub fade: f64,
    pub host: &'a str,
}

pub fn renderer(mode: Mode) -> Result<Renderer, String> {
    Renderer::new(GRID, mode)
}

pub fn frame(r: &mut Renderer, shot: &Shot, l: &Ledger, out: &mut Canvas) -> Draw {
    let (sw, sh, pw, ph) = (out.w as f64, out.h as f64, PW as f64, PH as f64);
    let p = r.pal.clone();
    // slow wander; one full round takes several minutes
    let (dx, dy) = (DRIFT * (l.t / 97.0).sin(), DRIFT * 0.8 * (l.t / 61.0 + 1.3).sin());
    let px = (sw * 0.085 + dx).round_ties_even();
    let py = ((sh - ph) / 2.0 + dy).round_ties_even();
    let face = p.face.map(|v| (v * 255.0).round() as u8);
    for d in out.data.as_chunks_mut::<4>().0 {
        d.copy_from_slice(&[face[2], face[1], face[0], 255]);
    }
    r.render(shot, out, px as i32, py as i32);

    with_cairo(out, |cr| {
        // portrait framed like the wallpaper's FIG panels
        cr.set_source_rgb(p.line[0], p.line[1], p.line[2]);
        cr.set_line_width(1.0);
        cr.rectangle(px - 10.5, py - 10.5, pw + 21.0, ph + 21.0);
        cr.stroke()?;
        for (cx, cy, sx, sy) in [(px - 10.0, py - 10.0, 1.0, 1.0), (px + pw + 10.0, py - 10.0, -1.0, 1.0),
                                 (px - 10.0, py + ph + 10.0, 1.0, -1.0), (px + pw + 10.0, py + ph + 10.0, -1.0, -1.0)] {
            line(cr, cx, cy, cx + 22.0 * sx, cy, p.ink2, 1.6)?;
            line(cr, cx, cy, cx, cy + 22.0 * sy, p.ink2, 1.6)?;
        }
        fill(cr, px, py - 40.0, 250.0, 22.0, p.face, 1.0)?;
        text(cr, px, py - 22.0, &format!("FIG. {:02} // {}", l.fig, l.subject.to_uppercase()), Style::new(11.0, p.ink2).bold().space(1.3))?;
        text(cr, px + pw, py - 22.0, &format!("F {:03} / {:03}", l.frame, l.frames), Style::new(11.0, p.ink2).right().space(0.9))?;

        // standby ledger, right of the portrait
        let (x, right, y) = (px + pw + 110.0, sw - 70.0 + dx, py + 40.0);
        text(cr, x, y, "FUTIST // STANDBY", Style::new(13.0, p.ink2).bold().space(2.4))?;
        line(cr, x, y + 16.0, right, y + 16.0, p.line, 1.0)?;
        let big = Style { font: SANS_COND, italic: true, ..Style::new(230.0, p.ink).bold().space(-6.0) };
        let w = text(cr, x - 8.0, y + 250.0, &l.clock.hhmm, big)?;
        text(cr, x + w + 6.0, y + 250.0, &l.clock.ss, Style::new(54.0, p.ink2).bold())?;
        text(cr, x, y + 310.0, &l.clock.date, Style::new(22.0, p.ink2).space(2.0))?;

        line(cr, x, y + 352.0, right, y + 352.0, p.line, 1.0)?;
        let s = l.idle_s;
        let mut rows = vec![
            ("IDLE", format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60), p.ink2),
            ("SIGNAL", format!("{}{}", meter(l.energy, 16), if l.quiet { "  QUIET" } else { "" }), p.ink),
            ("RATE", format!("{:.2}X   LOOP {:02}", l.rate, l.loops), p.ink2),
        ];
        if let Some(t) = l.track {
            let cut = if t.chars().count() <= 46 { t.to_owned() } else { t.chars().take(45).chain(['…']).collect() };
            rows.push(("PLAYING", cut, p.ink));
        }
        for (k, (name, value, color)) in rows.iter().enumerate() {
            let yy = y + 392.0 + k as f64 * 34.0;
            text(cr, x, yy, name, Style::new(13.0, p.ink2).bold().space(1.6))?;
            text(cr, x + 150.0, yy, value, Style::new(17.0, *color).space(0.6))?;
        }

        // beat bar under the ledger
        let bar_y = y + 392.0 + rows.len() as f64 * 34.0 + 6.0;
        fill(cr, x, bar_y, (right - x) * (0.04 + l.pulse).min(1.0), 3.0, p.accent, 1.0)?;

        // spectrum: columns of cells filling the space under the ledger
        let (top, bottom) = (bar_y + 50.0, py + ph - 46.0);
        let (cols, gap, cell) = (l.bars.len() as f64, 6.0, 12.0);
        let cw = (right - 60.0 - x - gap * (cols - 1.0)) / cols;
        let n = ((bottom - top) / (cell + 5.0)).floor().max(4.0) as i32;
        for (i, v) in l.bars.iter().enumerate() {
            let cx = x + i as f64 * (cw + gap);
            let lit = v * n as f64;
            for r in 0..n {
                let r = r as f64;
                let cy = bottom - (r + 1.0) * (cell + 5.0) + 5.0;
                let on = (lit - r).clamp(0.0, 1.0);
                if on > 0.0 {
                    fill(cr, cx, cy, cw, cell, if r + 1.0 >= lit - 1.0 { p.accent } else { p.ink2 }, 0.35 + 0.65 * on)?;
                } else {
                    fill(cr, cx, cy, cw, cell, p.line, 0.35)?;
                }
            }
        }
        text(cr, x, top - 14.0, "SPECTRUM  ·  16 BANDS  ·  PIPEWIRE", Style::new(11.0, p.ink2).space(1.6).alpha(0.8))?;
        text(cr, x, py + ph - 4.0, "PRESS ANY KEY  ·  MOVE THE MOUSE TO RETURN", Style::new(12.0, p.ink2).space(1.8).alpha(0.8))?;

        // accent side tab, bottom right, like the panel
        let (tx, ty) = (right, py + ph - 260.0);
        fill(cr, tx, ty, 34.0, 260.0, p.accent, 1.0)?;
        tab_label(cr, tx + 23.0, ty + 244.0, &format!("FUTIST // {}", l.host), Style::new(14.0, p.on_accent).bold().space(1.8))?;

        if l.fade < 1.0 {
            cr.set_source_rgba(0.0, 0.0, 0.0, 1.0 - l.fade);
            cr.paint()?;
        }
        Ok(())
    })
}
