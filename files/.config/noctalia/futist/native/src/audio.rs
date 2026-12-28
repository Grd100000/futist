//! Music levels from cava: overall energy, 16 bars and bass hits.
use crate::conf::portrait_dir;
use crate::sys::now;
use std::io::{ErrorKind, Read};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};

pub const BARS: usize = 16;

#[derive(Default)]
pub struct Levels {
    pub energy: f64,
    pub bars: [f64; BARS],
    pub beat_at: f64,
    pub beat_amp: f64,
    slow: f64,
}

impl Levels {
    /// One reading from cava, taken at time `now`.
    pub fn feed(&mut self, raw: &[u8; BARS], now: f64) {
        self.bars = raw.map(|b| b as f64 / 255.0);
        let bass = (self.bars[0] + self.bars[1] + self.bars[2]) / 3.0;
        self.energy = self.bars.iter().sum::<f64>() / BARS as f64;
        self.slow += (bass - self.slow) * 0.045; // about half a second of average at 40 readings a second
        if bass > 0.32 && bass - self.slow > 0.13 && now - self.beat_at > 0.18 {
            self.beat_at = now;
            self.beat_amp = (0.45 + (bass - self.slow) * 2.2).min(1.0);
        }
    }
}

/// The cava process, giving one byte per bar and reading.
pub struct Cava {
    conf: PathBuf,
    bars: usize,
    child: Option<Child>,
    retry_at: f64,
    part: Vec<u8>,
}

impl Cava {
    pub fn new(conf: PathBuf, bars: usize) -> Self {
        Cava { conf, bars, child: None, retry_at: 0.0, part: Vec::new() }
    }

    /// The pipe to wait on, if cava is running.
    pub fn fd(&self) -> Option<RawFd> {
        Some(self.child.as_ref()?.stdout.as_ref()?.as_raw_fd())
    }

    /// Hand each new reading to `f`; start cava (again) when needed. False when it just ended.
    pub fn read(&mut self, mut f: impl FnMut(&[u8])) -> bool {
        let Some(out) = self.child.as_mut().and_then(|c| c.stdout.as_mut()) else {
            if now() >= self.retry_at {
                self.start();
            }
            return true;
        };
        let mut buf = [0u8; 1024];
        let ended = loop {
            match out.read(&mut buf) {
                Ok(0) => break true,
                Ok(n) => self.part.extend_from_slice(&buf[..n]),
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(e) => break e.kind() != ErrorKind::WouldBlock,
            }
        };
        let whole = self.part.len() / self.bars * self.bars;
        self.part.drain(..whole).as_slice().chunks_exact(self.bars).for_each(&mut f);
        if ended {
            self.stop();
            self.retry_at = now() + 3.0;
        }
        !ended
    }

    fn start(&mut self) {
        self.retry_at = now() + 3.0;
        let mut cmd = Command::new("cava");
        cmd.arg("-p").arg(&self.conf).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
        // SAFETY: prctl is safe to call between fork and exec
        unsafe {
            cmd.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM); // end with us
                Ok(())
            });
        }
        match cmd.spawn() {
            Ok(c) => {
                if let Some(out) = &c.stdout {
                    unsafe { libc::fcntl(out.as_raw_fd(), libc::F_SETFL, libc::O_NONBLOCK) };
                }
                self.part.clear();
                self.child = Some(c);
            }
            Err(e) => {
                eprintln!("cava: {e}");
                self.retry_at = now() + 60.0;
            }
        }
    }

    fn stop(&mut self) {
        if let Some(mut c) = self.child.take() {
            unsafe { libc::kill(c.id() as i32, libc::SIGTERM) };
            let _ = c.wait();
        }
    }
}

impl Drop for Cava {
    fn drop(&mut self) {
        self.stop();
    }
}

pub struct Audio {
    pub levels: Levels,
    cava: Cava,
    demo: bool,
}

impl Audio {
    /// FUTIST_DEMO replaces cava with a made-up 124 bpm beat, for testing without music.
    pub fn new() -> Self {
        let demo = std::env::var_os("FUTIST_DEMO").is_some();
        Audio { levels: Levels::default(), cava: Cava::new(portrait_dir().join("cava.conf"), BARS), demo }
    }

    pub fn fd(&self) -> Option<RawFd> {
        self.cava.fd()
    }

    /// Take in whatever cava has written.
    pub fn update(&mut self) {
        let t = now();
        if self.demo {
            let ph = (t * 124.0 / 60.0).fract();
            self.levels.energy = 0.35 + 0.25 * (-ph * 6.0).exp();
            for (i, b) in self.levels.bars.iter_mut().enumerate() {
                *b = (0.9 - i as f64 * 0.05) * (0.4 + 0.6 * (-ph * 4.0).exp());
            }
            if ph < 0.1 && t - self.levels.beat_at > 0.3 {
                (self.levels.beat_at, self.levels.beat_amp) = (t, 0.9);
            }
            return;
        }
        let levels = &mut self.levels;
        if !self.cava.read(|raw| levels.feed(raw.try_into().expect("one byte per bar"), t)) {
            self.levels = Levels { beat_at: self.levels.beat_at, ..Default::default() };
        }
    }
}

impl Default for Audio {
    fn default() -> Self {
        Self::new()
    }
}
