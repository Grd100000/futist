//! Futist's portrait panel and screensaver: idle-loop clips drawn as a dithered image that reacts to music.
//! A port of portrait/render.py, portrait/futist-portrait.py, screensaver/saver_render.py and
//! screensaver/futist-screensaver.py; the drawing must stay the same as there (see examples/check.rs).
pub mod audio;
pub mod bus;
pub mod clip;
pub mod conf;
pub mod hypr;
pub mod overlay;
pub mod panel;
pub mod player;
pub mod render;
pub mod rng;
pub mod saver;
pub mod standby;
pub mod sys;
pub mod wl;
