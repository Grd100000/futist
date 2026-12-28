//! Cairo helpers, and the frame, labels and readouts on top of the desktop panel's picture.
use crate::conf::{Palette, Rgb};
use crate::render::{Canvas, CELL};
use cairo::{Context, FontSlant, FontWeight, Format, ImageSurface};

pub const MONO: &str = "IBM Plex Mono";
pub const SANS_COND: &str = "IBM Plex Sans Condensed";

/// Drawing errors here mean the surface itself is broken; the frame is then skipped and logged.
pub type Draw = Result<(), cairo::Error>;

pub struct Style {
    pub size: f64,
    pub color: Rgb,
    pub alpha: f64,
    pub font: &'static str,
    pub bold: bool,
    pub italic: bool,
    pub spacing: f64,
    pub right: bool,
}

impl Style {
    pub fn new(size: f64, color: Rgb) -> Self {
        Style { size, color, alpha: 1.0, font: MONO, bold: false, italic: false, spacing: 0.0, right: false }
    }
    pub fn bold(mut self) -> Self {
        self.bold = true;
        self
    }
    pub fn space(mut self, s: f64) -> Self {
        self.spacing = s;
        self
    }
    pub fn right(mut self) -> Self {
        self.right = true;
        self
    }
    pub fn alpha(mut self, a: f64) -> Self {
        self.alpha = a;
        self
    }
}

/// Draw text letter by letter with extra spacing; returns its width.
pub fn text(cr: &Context, mut x: f64, y: f64, s: &str, st: Style) -> Result<f64, cairo::Error> {
    cr.select_font_face(st.font, if st.italic { FontSlant::Italic } else { FontSlant::Normal },
                        if st.bold { FontWeight::Bold } else { FontWeight::Normal });
    cr.set_font_size(st.size);
    cr.set_source_rgba(st.color[0], st.color[1], st.color[2], st.alpha);
    let mut buf = [0u8; 4];
    let mut widths = Vec::with_capacity(s.len());
    for c in s.chars() {
        widths.push(cr.text_extents(c.encode_utf8(&mut buf))?.x_advance());
    }
    let total = widths.iter().sum::<f64>() + st.spacing * widths.len().saturating_sub(1) as f64;
    if st.right {
        x -= total;
    }
    for (c, w) in s.chars().zip(widths) {
        cr.move_to(x, y);
        cr.show_text(c.encode_utf8(&mut buf))?;
        x += w + st.spacing;
    }
    Ok(total)
}

pub fn fill(cr: &Context, x: f64, y: f64, w: f64, h: f64, c: Rgb, alpha: f64) -> Draw {
    cr.set_source_rgba(c[0], c[1], c[2], alpha);
    cr.rectangle(x, y, w, h);
    cr.fill()
}

pub fn line(cr: &Context, x1: f64, y1: f64, x2: f64, y2: f64, c: Rgb, width: f64) -> Draw {
    cr.set_source_rgb(c[0], c[1], c[2]);
    cr.set_line_width(width);
    cr.move_to(x1, y1);
    cr.line_to(x2, y2);
    cr.stroke()
}

/// Sideways label on an accent tab.
pub fn tab_label(cr: &Context, x: f64, y: f64, s: &str, st: Style) -> Draw {
    cr.save()?;
    cr.translate(x, y);
    cr.rotate(-std::f64::consts::FRAC_PI_2);
    text(cr, 0.0, 0.0, s, st)?;
    cr.restore()
}

/// "####....": level 0..1 over n characters.
pub fn meter(level: f64, n: usize) -> String {
    let on = (level * n as f64).round_ties_even();
    (0..n).map(|i| if (i as f64) < on { '#' } else { '.' }).collect()
}

/// Run cairo drawing directly on the canvas memory.
pub fn with_cairo(out: &mut Canvas, f: impl FnOnce(&Context) -> Draw) -> Draw {
    assert!(out.data.len() >= out.w * out.h * 4);
    // SAFETY: the surface lives only inside this function, while `out` is borrowed mutably; size checked above
    let surf = unsafe {
        ImageSurface::create_for_data_unsafe(out.data.as_mut_ptr(), Format::Rgb24, out.w as i32, out.h as i32, out.w as i32 * 4)
    }?;
    let res = Context::new(&surf).and_then(|cr| f(&cr));
    surf.finish(); // cairo must not touch the memory after this
    res
}

/// Readouts of the desktop panel.
pub struct Info<'a> {
    pub fig: usize,
    pub subject: &'a str,
    pub source: &'a str,
    pub frame: usize,
    pub frames: usize,
    pub energy: f64,
    pub rate: f64,
    pub loops: u32,
    pub idle: bool,
    pub pulse: f64,
    pub host: &'a str,
}

pub fn panel(cr: &Context, w: f64, h: f64, p: &Palette, i: &Info) -> Draw {
    // outer frame and corner brackets, same as the wallpaper frames
    cr.set_source_rgb(p.line[0], p.line[1], p.line[2]);
    cr.set_line_width(1.0);
    cr.rectangle(0.5, 0.5, w - 1.0, h - 1.0);
    cr.stroke()?;
    let (b, o) = (14.0, 6.0);
    for (cx, cy, dx, dy) in [(o, o, 1.0, 1.0), (w - o, o, -1.0, 1.0), (o, h - o, 1.0, -1.0), (w - o, h - o, -1.0, -1.0)] {
        line(cr, cx, cy + 0.5 * dy, cx + b * dx, cy + 0.5 * dy, p.ink2, 1.2)?;
        line(cr, cx + 0.5 * dx, cy, cx + 0.5 * dx, cy + b * dy, p.ink2, 1.2)?;
    }
    // title tab, top left; frame counter, top right
    fill(cr, 16.0, 14.0, 232.0, 26.0, p.face, 1.0)?;
    text(cr, 26.0, 31.0, &format!("FIG. {:02} // {}", i.fig, i.subject.to_uppercase()), Style::new(10.5, p.ink2).bold().space(1.2))?;
    fill(cr, w - 150.0, 14.0, 134.0, 26.0, p.face, 1.0)?;
    text(cr, w - 26.0, 31.0, &format!("F {:03} / {:03}", i.frame, i.frames), Style::new(10.0, p.ink2).right().space(0.8))?;

    // caption block, bottom left
    let (x, y, bw, bh) = (16.0, h - 106.0, 270.0, 90.0);
    fill(cr, x, y, bw, bh, p.face, 1.0)?;
    line(cr, x, y + 0.5, x + bw, y + 0.5, p.line, 1.0)?;
    let rows = [
        format!("SOURCE · {}", i.source),
        format!("DITHER · BAYER 4X4 · 5 TONES · {CELL}PX"),
        format!("RATE   · {:.2}X  LOOP {:02}", i.rate, i.loops),
        format!("SIGNAL · {}{}", meter(i.energy, 12), if i.idle { "  IDLE" } else { "" }),
    ];
    for (k, row) in rows.iter().enumerate() {
        text(cr, x + 10.0, y + 22.0 + k as f64 * 17.0, row, Style::new(10.0, if k < 3 { p.ink2 } else { p.ink }))?;
    }

    // accent side tab, bottom right, with the beat bar on its edge
    let (tx, ty) = (w - 46.0, h - 250.0);
    fill(cr, tx, ty, 30.0, 220.0, p.accent, 1.0)?;
    tab_label(cr, tx + 20.0, ty + 205.0, &format!("FUTIST // {}", i.host), Style::new(12.0, p.on_accent).bold().space(1.5))?;
    if i.pulse > 0.05 {
        fill(cr, tx - 6.0, ty, 3.0, 220.0 * i.pulse.min(1.0), p.accent, 1.0)?;
    }
    Ok(())
}
