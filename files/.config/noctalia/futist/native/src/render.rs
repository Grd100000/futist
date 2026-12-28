//! Clip frame -> dithered picture in the scheme's five tones plus the accent, with music-driven glitches.
use crate::clip::{Clip, Grid};
use crate::conf::{Mode, Palette};
use crate::rng::Rng;

/// Dither dot size in pixels.
pub const CELL: usize = 2;
const BAYER: [[f32; 4]; 4] = [[0., 8., 2., 10.], [12., 4., 14., 6.], [3., 11., 1., 9.], [15., 7., 13., 5.]];

/// What one frame shows.
pub struct Shot<'a> {
    pub clip: &'a Clip,
    pub pos: f64,
    /// The character being dissolved in: clip, position, progress 0..1.
    pub next: Option<(&'a Clip, f64, f64)>,
    pub glitch: f64,
    pub flash: f64,
    pub rgbsplit: f64,
}

/// A 32-bit BGRX image to draw into.
pub struct Canvas<'a> {
    pub data: &'a mut [u8],
    pub w: usize,
    pub h: usize,
}

pub struct Renderer {
    pub pal: Palette,
    pub grid: Grid,
    pub rng: Rng,
    pub noise: Vec<f32>,
    lum: Vec<f32>,
    acc: Vec<u8>,
    lum2: Vec<f32>,
    acc2: Vec<u8>,
    tone: Vec<u8>,
}

impl Renderer {
    pub fn new(grid: Grid, mode: Mode) -> Result<Self, String> {
        let mut rng = Rng::from_time();
        let across = grid.w / 5 + 1;
        let blocks: Vec<f32> = (0..across * (grid.h / 5 + 1)).map(|_| rng.unit() as f32).collect();
        // blocks of 5 dots for the dissolve between characters
        let noise = (0..grid.dots()).map(|i| blocks[i / grid.w / 5 * across + i % grid.w / 5]).collect();
        let n = grid.dots();
        Ok(Renderer {
            pal: Palette::load(mode)?, grid, rng, noise,
            lum: vec![0.0; n], acc: vec![0; n], lum2: Vec::new(), acc2: Vec::new(), tone: vec![0; n],
        })
    }

    /// Draw the picture with its top-left corner at (ox, oy); what falls outside the canvas is cut off.
    pub fn render(&mut self, s: &Shot, out: &mut Canvas, ox: i32, oy: i32) {
        s.clip.frame(s.pos, &mut self.lum, &mut self.acc);
        let mut g = s.glitch;
        if let Some((clip, pos, t)) = s.next.filter(|n| n.2 > 0.0) {
            self.lum2.resize(self.grid.dots(), 0.0);
            self.acc2.resize(self.grid.dots(), 0);
            clip.frame(pos, &mut self.lum2, &mut self.acc2);
            for i in 0..self.noise.len() {
                if self.noise[i] < t as f32 {
                    self.lum[i] = self.lum2[i];
                    self.acc[i] = self.acc2[i];
                }
            }
            g = g.max((std::f64::consts::PI * t).sin());
        } else if s.next.is_none() && !self.lum2.is_empty() {
            (self.lum2, self.acc2) = (Vec::new(), Vec::new());
        }
        if g > 0.04 {
            self.tear(g);
        }
        self.dither(s.flash as f32 * 0.18);
        if g > 0.35 {
            self.blocks(g);
        }
        self.paint(s.rgbsplit, out, ox, oy);
    }

    /// tone = floor((lum^gamma + lift) * 4 + bayer - 0.5) in 0..=4. Solved for lum, so each dot only needs
    /// four comparisons and the power function runs 64 times a frame.
    fn dither(&mut self, lift: f32) {
        let inv = 1.0 / self.pal.gamma;
        let w = self.grid.w;
        for (y, (lum, tone)) in self.lum.chunks_exact(w).zip(self.tone.chunks_exact_mut(w)).enumerate() {
            let cut: [[f32; 4]; 4] = std::array::from_fn(|x| std::array::from_fn(|k| {
                let t = (BAYER[y % 4][x] + 0.5) / 16.0;
                let need = (k as f32 + 1.5 - t) / 4.0 - lift;
                if need <= 0.0 { f32::NEG_INFINITY } else { need.powf(inv) }
            }));
            for (l4, t4) in lum.chunks(4).zip(tone.chunks_mut(4)) {
                for x in 0..l4.len() {
                    let (l, c) = (l4[x], &cut[x]);
                    t4[x] = (l >= c[0]) as u8 + (l >= c[1]) as u8 + (l >= c[2]) as u8 + (l >= c[3]) as u8;
                }
            }
        }
    }

    /// Shift a few bands of rows sideways.
    fn tear(&mut self, g: f64) {
        let Grid { w, h } = self.grid;
        for _ in 0..(2.0 + 7.0 * g) as i32 {
            let y = self.rng.below(h);
            let n = self.rng.int(1, (3.0 + 14.0 * g) as i32) as usize;
            let dx = (self.rng.sign() * self.rng.uniform(0.3, 1.0) * 34.0 * g) as i32;
            let dx = dx.rem_euclid(w as i32) as usize;
            for row in y..(y + n).min(h) {
                self.lum[row * w..(row + 1) * w].rotate_right(dx);
                self.acc[row * w..(row + 1) * w].rotate_right(dx);
            }
        }
    }

    /// Invert or displace a few rectangles.
    fn blocks(&mut self, g: f64) {
        let Grid { w, h } = self.grid;
        for _ in 0..self.rng.int(1, 1 + (3.0 * g) as i32) {
            let (bw, bh) = (self.rng.int(12, 70) as usize, self.rng.int(4, 26) as usize);
            let (x, y) = (self.rng.below(w - bw), self.rng.below(h - bh));
            if self.rng.unit() < 0.5 {
                for row in y..y + bh {
                    self.tone[row * w + x..][..bw].iter_mut().for_each(|t| *t = 4 - *t);
                }
            } else {
                let (sx, sy) = (self.rng.below(w - bw), self.rng.below(h - bh));
                let copy: Vec<u8> = (sy..sy + bh).flat_map(|r| self.tone[r * w + sx..][..bw].iter().copied()).collect();
                for (row, src) in (y..y + bh).zip(copy.chunks_exact(bw)) {
                    self.tone[row * w + x..][..bw].copy_from_slice(src);
                }
            }
        }
    }

    /// Tones to pixels: colour split, faint scanlines (every 4th row at 88 %).
    fn paint(&self, rgbsplit: f64, out: &mut Canvas, ox: i32, oy: i32) {
        let Grid { w, h } = self.grid;
        let mut lut = [[0u8; 3]; 10]; // 0..5 tones, 5..10 accent
        lut[..5].copy_from_slice(&self.pal.lut);
        lut[5..].fill(self.pal.accent_u8);
        let dark = lut.map(|c| c.map(|v| (v as f32 * 0.88) as u8));
        let pw = (w * CELL) as i32;
        let k = (rgbsplit * 7.0).round_ties_even() as i32;
        let (x0, x1) = ((-ox).clamp(0, pw), (out.w as i32 - ox).clamp(0, pw));
        if x1 <= x0 {
            return;
        }
        for y in 0..h * CELL {
            let sy = oy + y as i32;
            if sy < 0 || sy >= out.h as i32 {
                continue;
            }
            let lut = if y % 4 == 1 { &dark } else { &lut };
            let (tone, acc) = (&self.tone[y / CELL * w..][..w], &self.acc[y / CELL * w..][..w]);
            let at = |x: i32| {
                let d = x as usize / CELL;
                lut[(tone[d] + acc[d] * 5) as usize]
            };
            let start = (sy as usize * out.w + (ox + x0) as usize) * 4;
            let row = &mut out.data[start..start + (x1 - x0) as usize * 4];
            for (px, x) in row.as_chunks_mut::<4>().0.iter_mut().zip(x0..x1) {
                let (r, g, b) = if k == 0 {
                    let c = at(x);
                    (c[0], c[1], c[2])
                } else {
                    (at((x - k).rem_euclid(pw))[0], at(x)[1], at((x + k).rem_euclid(pw))[2])
                };
                px.copy_from_slice(&[b, g, r, 255]);
            }
        }
    }
}
