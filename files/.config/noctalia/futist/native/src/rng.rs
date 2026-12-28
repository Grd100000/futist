//! Small random generator for glitches and picks (xorshift64*), plus a replay mode for tests.
use std::collections::VecDeque;

pub enum Rng {
    Xor(u64),
    /// Hands out recorded values, so a test can repeat what the Python version drew.
    Replay(VecDeque<f64>),
}

impl Rng {
    pub fn from_time() -> Self {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos() as u64).unwrap_or(1);
        Rng::Xor((t ^ ((std::process::id() as u64) << 32)) | 1)
    }

    fn next(&mut self) -> f64 {
        match self {
            Rng::Xor(s) => {
                *s ^= *s >> 12;
                *s ^= *s << 25;
                *s ^= *s >> 27;
                (s.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 11) as f64 / (1u64 << 53) as f64
            }
            Rng::Replay(q) => q.pop_front().expect("replay ran out"),
        }
    }

    /// Whole number in a..=b.
    pub fn int(&mut self, a: i32, b: i32) -> i32 {
        let v = self.next();
        match self {
            Rng::Xor(_) => a + (v * (b.max(a) - a + 1) as f64) as i32,
            Rng::Replay(_) => v as i32,
        }
    }

    pub fn below(&mut self, n: usize) -> usize {
        self.int(0, n as i32 - 1) as usize
    }

    pub fn uniform(&mut self, a: f64, b: f64) -> f64 {
        let v = self.next();
        match self {
            Rng::Xor(_) => a + v * (b - a),
            Rng::Replay(_) => v,
        }
    }

    pub fn sign(&mut self) -> f64 {
        let v = self.next();
        match self {
            Rng::Xor(_) => if v < 0.5 { -1.0 } else { 1.0 },
            Rng::Replay(_) => v,
        }
    }

    pub fn unit(&mut self) -> f64 {
        self.uniform(0.0, 1.0)
    }
}
