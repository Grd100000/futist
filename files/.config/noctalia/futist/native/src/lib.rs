//! Futist's portrait panel and screensaver: idle-loop clips drawn as a dithered image that reacts to music.
//! A port of portrait/render.py, portrait/futist-portrait.py, screensaver/saver_render.py and
//! screensaver/futist-screensaver.py; the drawing must stay the same as there (see examples/check.rs).
//! Also the background helpers: keyboard lights, Bluetooth pairing, game mode, ComfyUI watcher.
pub mod audio;
pub mod bluetooth;
pub mod bus;
pub mod clip;
pub mod comfy;
pub mod conf;
pub mod gamemode;
pub mod hypr;
pub mod keyboard;
pub mod keys;
pub mod overlay;
pub mod panel;
pub mod player;
pub mod render;
pub mod rng;
pub mod saver;
pub mod sdbus;
pub mod signals;
pub mod standby;
pub mod sys;
pub mod wl;
