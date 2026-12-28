//! Which character plays, where in its loop, and how the music pushes it. Shared by panel and screensaver.
use crate::log;
use crate::audio::{Levels, BARS};
use crate::clip::{roster, Clip, Entry, Grid};
use crate::render::Shot;
use crate::rng::Rng;
use crate::sys::{background, now, release_memory};
use std::collections::HashSet;
use std::sync::mpsc::{Receiver, TryRecvError};

const CLIP_FPS: f64 = 24.0;
/// Seconds of dissolve between characters.
const TRANS_S: f64 = 0.7;

pub struct Rules {
    /// Change character after this many loops.
    pub switch_loops: u32,
    /// Shortest time between changes, seconds.
    pub gap: f64,
    /// Glitch strength when a change starts.
    pub kick: f64,
    pub start_rate: f64,
}

struct Loading {
    who: usize,
    why: &'static str,
    clip: Receiver<Result<Clip, String>>,
}

struct Next {
    who: usize,
    clip: Clip,
    pos: f64,
    trans: f64,
}

pub struct Player {
    tag: &'static str,
    rules: Rules,
    grid: Grid,
    entries: Vec<Entry>,
    failed: HashSet<usize>,
    who: usize,
    clip: Clip,
    loading: Option<Loading>,
    next: Option<Next>,
    pos: f64,
    since: u32,
    last_switch: f64,
    quiet_for: f64,
    seen_beat: f64,
    next_micro: f64,
    rng: Rng,
    pub loops: u32,
    pub rate: f64,
    pub energy: f64,
    pub pulse: f64,
    pub bars: [f64; BARS],
}

impl Player {
    /// Loads the first character right away; the others stay on disk.
    pub fn new(tag: &'static str, grid: Grid, rules: Rules) -> Self {
        let (t, entries, mut rng, mut failed) = (now(), roster(), Rng::from_time(), HashSet::new());
        let (who, clip) = loop {
            let Some(i) = pick(&entries, &failed, None, &mut rng) else { break (0, Clip::blank(grid)) };
            match Clip::open(&entries[i].path, &entries[i].title, grid) {
                Ok(c) => break (i, c),
                Err(e) => {
                    log!(tag, "{e}");
                    failed.insert(i);
                }
            }
        };
        release_memory();
        log!(tag, "cast of {}, starting with {} ({:.1}s)", entries.len(), clip.title, now() - t);
        Player {
            tag, grid, entries, failed, who, clip, loading: None, next: None, pos: 0.0, since: 0, last_switch: now(),
            quiet_for: 99.0, seen_beat: 0.0, next_micro: now() + 8.0, rng, loops: 0, rate: rules.start_rate,
            energy: 0.0, pulse: 0.0, bars: [0.0; BARS], rules,
        }
    }

    pub fn quiet(&self) -> bool {
        self.quiet_for > 2.0
    }
    pub fn title(&self) -> &str {
        &self.clip.title
    }
    pub fn source(&self) -> &str {
        &self.clip.source
    }
    pub fn fig(&self) -> usize {
        self.who + 1
    }
    pub fn frame(&self) -> usize {
        self.pos as usize
    }
    pub fn frames(&self) -> usize {
        self.clip.loop_len
    }
    /// Characters in memory and their size, for tests.
    pub fn held(&self) -> (usize, usize) {
        let next = self.next.as_ref().map_or(0, |n| n.clip.bytes());
        (1 + self.next.is_some() as usize, self.clip.bytes() + next)
    }

    /// Start loading another character; the dissolve begins once it is in memory.
    pub fn request_switch(&mut self, why: &'static str) {
        if self.next.is_some() || self.loading.is_some() || now() - self.last_switch <= self.rules.gap {
            return;
        }
        if let Some(who) = pick(&self.entries, &self.failed, Some(self.who), &mut self.rng) {
            let (path, title, grid) = (self.entries[who].path.clone(), self.entries[who].title.clone(), self.grid);
            self.loading = Some(Loading { who, why, clip: background(move || Clip::open(&path, &title, grid)) });
        }
    }

    fn start_switch(&mut self) {
        let Some(l) = &self.loading else { return };
        let (who, why) = (l.who, l.why);
        match l.clip.try_recv() {
            Err(TryRecvError::Empty) => return,
            Ok(Ok(clip)) => {
                log!(self.tag, "switch ({why}) -> {}", clip.title);
                self.next = Some(Next { who, clip, pos: 0.0, trans: 0.0 });
                self.last_switch = now();
                self.pulse = self.pulse.max(self.rules.kick);
            }
            Ok(Err(e)) => {
                log!(self.tag, "{e}");
                self.failed.insert(who);
            }
            Err(TryRecvError::Disconnected) => {
                self.failed.insert(who);
            }
        }
        self.loading = None;
    }

    /// Move everything on by dt seconds.
    pub fn advance(&mut self, dt: f64, a: &Levels) {
        let ease = |s: f64| 1.0 - (-dt / s).exp();
        self.energy += (a.energy - self.energy) * ease(0.6);
        self.quiet_for = if a.energy < 0.02 { self.quiet_for + dt } else { 0.0 };
        let quiet = self.quiet();
        let target = if quiet { 0.7 } else { (0.85 + 0.7 * self.energy).min(1.5) };
        self.rate += (target - self.rate) * ease(0.8);
        if a.beat_at > self.seen_beat {
            self.seen_beat = a.beat_at;
            self.pulse = self.pulse.max(a.beat_amp);
        }
        if quiet && now() > self.next_micro {
            // rare small glitch while silent
            self.pulse = self.pulse.max(0.3);
            self.next_micro = now() + self.rng.uniform(9.0, 16.0);
        }
        self.pulse *= (-dt / 0.16).exp();
        for (bar, v) in self.bars.iter_mut().zip(a.bars) {
            let v = if quiet { 0.0 } else { v };
            *bar = if v > *bar { v } else { *bar + (v - *bar) * (7.0 * dt).min(1.0) };
        }

        let step = dt * CLIP_FPS * self.rate;
        self.pos += step;
        if self.pos >= self.clip.loop_len as f64 {
            self.pos -= self.clip.loop_len as f64;
            self.loops += 1;
            self.since += 1;
            if self.since >= self.rules.switch_loops {
                self.request_switch("loops");
            }
        }
        self.start_switch();
        if let Some(n) = &mut self.next {
            n.pos += step;
            n.trans += dt / TRANS_S;
        }
        if let Some(n) = self.next.take_if(|n| n.trans >= 1.0) {
            (self.who, self.clip, self.pos, self.since) = (n.who, n.clip, n.pos, 0);
            release_memory();
        }
    }

    pub fn shot(&self) -> Shot<'_> {
        let p = self.pulse;
        Shot {
            clip: &self.clip,
            pos: self.pos,
            next: self.next.as_ref().map(|n| (&n.clip, n.pos, n.trans)),
            glitch: p.powf(1.4),
            flash: (p - 0.55).max(0.0) * 2.0,
            rgbsplit: (p * 0.9 + 0.12 * self.energy).min(1.0),
        }
    }
}

fn pick(entries: &[Entry], failed: &HashSet<usize>, avoid: Option<usize>, rng: &mut Rng) -> Option<usize> {
    let others: Vec<usize> = (0..entries.len()).filter(|i| Some(*i) != avoid && !failed.contains(i)).collect();
    (!others.is_empty()).then(|| others[rng.below(others.len())])
}
