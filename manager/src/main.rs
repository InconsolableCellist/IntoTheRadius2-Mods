//! ItR2 Mod Manager: switch, install, update and look after Into the Radius 2 mods.
#![cfg_attr(not(test), windows_subsystem = "windows")]

mod core;

use crate::core::{Action, Game, Kind, Mod, Plan};
use anyhow::{Context as _, Result};
use eframe::egui::{self, Color32, RichText};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

const GREEN: Color32 = Color32::from_rgb(112, 200, 120);
const AMBER: Color32 = Color32::from_rgb(232, 178, 82);
const RED: Color32 = Color32::from_rgb(236, 106, 94);
const FAINT: Color32 = Color32::from_rgb(160, 166, 172);

fn data_dir() -> PathBuf {
    PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_default()).join("ItR2ModManager")
}
/// Where the game keeps its own crash reports.
fn crash_dir() -> PathBuf {
    PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_default()).join("IntoTheRadius2/Saved/Crashes")
}
fn home(sub: &str) -> PathBuf {
    PathBuf::from(std::env::var_os("USERPROFILE").unwrap_or_default()).join(sub)
}
fn steam_dir() -> Option<PathBuf> {
    let key = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER).open_subkey("Software\\Valve\\Steam").ok()?;
    key.get_value::<String, _>("SteamPath").ok().map(PathBuf::from)
}

/// Is the game open? Its files are locked then, and it reads the mods only when it starts.
fn game_running() -> bool {
    use windows_sys::Win32::Foundation::{CloseHandle, INVALID_HANDLE_VALUE};
    use windows_sys::Win32::System::Diagnostics::ToolHelp::*;
    // SAFETY: a snapshot of our own, walked with a structure of the size the call asks for.
    unsafe {
        let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if snap == INVALID_HANDLE_VALUE {
            return false;
        }
        let mut e: PROCESSENTRY32W = std::mem::zeroed();
        e.dwSize = size_of::<PROCESSENTRY32W>() as u32;
        let (mut found, mut more) = (false, Process32FirstW(snap, &mut e) != 0);
        while more && !found {
            let n = e.szExeFile.iter().position(|c| *c == 0).unwrap_or(0);
            found = String::from_utf16_lossy(&e.szExeFile[..n]).eq_ignore_ascii_case("IntoTheRadius2-Win64-Shipping.exe");
            more = Process32NextW(snap, &mut e) != 0;
        }
        CloseHandle(snap);
        found
    }
}

/// Text files open in Notepad: .md and .log have no program on many PCs.
fn open_text(p: &Path) -> Result<()> {
    Command::new("notepad.exe").arg(p).spawn().map(|_| ()).context("opening Notepad")
}
fn open_folder(p: &Path) -> Result<()> {
    Command::new("explorer.exe").arg(p).spawn().map(|_| ()).context("opening the folder")
}

/// The newest of our packages in Downloads that has something newer than what is installed.
fn look_in_downloads(game: &Game) -> Option<Plan> {
    let mut zips: Vec<_> = std::fs::read_dir(home("Downloads")).ok()?.flatten().map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|e| e.eq_ignore_ascii_case("zip")) && p.file_name().is_some_and(|n| n.to_string_lossy().starts_with("ItR2")))
        .collect();
    zips.sort_by_key(|p| std::cmp::Reverse(p.metadata().and_then(|m| m.modified()).ok()));
    zips.iter().take(12).filter_map(|p| game.plan(p).ok()).find(|p| p.newer() && !p.older())
}

struct App {
    game: Option<Game>,
    mods: Vec<Mod>,
    running: bool,
    refreshed: Instant,
    message: Option<(String, Color32)>,
    /// A package waiting for a yes.
    plan: Option<Plan>,
    /// More packages dropped together, offered one after the other.
    queue: Vec<PathBuf>,
    found: Option<Plan>,
    search: Option<Receiver<Option<Plan>>>,
    ask_undo: bool,
    backups: PathBuf,
    shot: Option<PathBuf>,
    frames: u32,
}

impl App {
    fn new(game: Option<Game>, backups: PathBuf) -> App {
        let mut a = App { game: None, mods: vec![], running: false, refreshed: Instant::now(), message: None, plan: None, queue: vec![], found: None, search: None, ask_undo: false, backups, shot: None, frames: 0 };
        if let Some(g) = game {
            a.use_game(g);
        }
        a
    }

    fn use_game(&mut self, g: Game) {
        self.game = Some(g);
        self.refresh();
        self.search_downloads();
    }

    fn search_downloads(&mut self) {
        let (Some(g), (tx, rx)) = (self.game.clone(), channel()) else { return };
        self.found = None;
        self.search = Some(rx);
        std::thread::spawn(move || tx.send(look_in_downloads(&g)));
    }

    fn refresh(&mut self) {
        self.running = game_running();
        self.mods = self.game.as_ref().map(Game::list).unwrap_or_default();
        self.refreshed = Instant::now();
    }

    fn say(&mut self, r: Result<String>) {
        self.message = Some(match r {
            Ok(t) => (t, GREEN),
            Err(e) => (format!("{e:#}"), RED),
        });
        self.refresh();
    }
    fn check(&mut self, r: Result<()>) {
        if let Err(e) = r {
            self.message = Some((format!("{e:#}"), RED));
        }
    }

    fn choose_game(&mut self) {
        if let Some(d) = rfd::FileDialog::new().set_title("Choose the Into the Radius 2 folder").pick_folder() {
            match Game::open(&d) {
                Ok(g) => {
                    let _ = std::fs::create_dir_all(data_dir()).and_then(|()| std::fs::write(data_dir().join("game.txt"), g.dir.to_string_lossy().as_bytes()));
                    self.message = None;
                    self.use_game(g);
                }
                Err(e) => self.check(Err(e)),
            }
        }
    }

    fn offer(&mut self, zip: &Path) {
        if let Some(g) = &self.game {
            match g.plan(zip) {
                Ok(p) => (self.plan, self.message) = (Some(p), None),
                Err(e) => self.check(Err(e.context(zip.file_name().unwrap_or_default().to_string_lossy().into_owned()))),
            }
        }
    }

    fn header(&mut self, ui: &mut egui::Ui) {
        ui.horizontal(|ui| {
            ui.heading(RichText::new("Into the Radius 2 mods").size(22.0).strong());
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.label(RichText::new(concat!("manager ", env!("CARGO_PKG_VERSION"))).small().color(FAINT));
            });
        });
        let Some(g) = self.game.clone() else {
            ui.add_space(8.0);
            ui.label("The game was not found in your Steam folders.");
            if ui.button("Choose the game folder…").clicked() {
                self.choose_game();
            }
            return;
        };
        ui.horizontal(|ui| {
            ui.label(RichText::new(g.dir.display().to_string()).small().color(FAINT));
            if ui.small_button("Change…").clicked() {
                self.choose_game();
            }
        });
        if self.running {
            ui.add_space(4.0);
            ui.colored_label(AMBER, "The game is running. Close it to switch or install mods.");
        }
        ui.add_space(8.0);
        match g.mods_on() {
            Some(mut on) => {
                let text = if on { "All mods: on" } else { "All mods: off. The game starts without any mod." };
                if ui.add_enabled(!self.running, egui::Checkbox::new(&mut on, RichText::new(text).strong())).changed() {
                    let r = g.set_mods_on(on).map(|()| if on { "Mods are on." } else { "All mods are off. Your settings are kept." }.to_owned());
                    self.say(r);
                }
            }
            None if !self.mods.is_empty() => {
                ui.colored_label(AMBER, "The loader UE4SS is missing, so UE4SS mods do not start. Our mod zips bring it.");
            }
            None => {
                ui.label("No mods are installed yet. Drop a mod package (.zip) on this window, or use Install package.");
            }
        }
    }

    fn mod_row(&mut self, ui: &mut egui::Ui, m: &Mod, all_on: bool) {
        egui::Frame::group(ui.style()).inner_margin(10).show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal(|ui| {
                let mut on = m.enabled;
                let name = RichText::new(&m.name).size(15.0).strong();
                let name = if on && all_on { name } else { name.color(FAINT) };
                if ui.add_enabled(!self.running, egui::Checkbox::new(&mut on, name)).changed()
                    && let Some(g) = &self.game {
                        let r = g.set_enabled(m, on).map(|()| format!("{} is {} from the next start of the game.", m.name, if on { "on" } else { "off" }));
                        self.say(r);
                    }
                let by = if m.author.is_empty() { String::new() } else { format!("by {}", m.author) };
                ui.label(RichText::new(format!("{}  {by}", m.version).trim()).color(FAINT));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.button("Folder").clicked() {
                        let r = open_folder(&m.folder);
                        self.check(r);
                    }
                    if let Some(p) = &m.log
                        && ui.button("Latest log").clicked()
                    {
                        let r = open_text(p);
                        self.check(r);
                    }
                    if let Some(p) = &m.readme
                        && ui.button("Read me").clicked()
                    {
                        let r = open_text(p);
                        self.check(r);
                    }
                    if let Some(p) = &m.settings
                        && ui.button("Settings").clicked()
                    {
                        let r = open_text(p);
                        self.check(r);
                    }
                });
            });
            if !m.about.is_empty() {
                ui.label(RichText::new(&m.about).color(FAINT));
            }
        });
    }

    fn mod_list(&mut self, ui: &mut egui::Ui) {
        let mods = self.mods.clone();
        let all_on = self.game.as_ref().and_then(Game::mods_on) == Some(true);
        let mut section = "";
        for m in &mods {
            let s = if m.known { "Mods" } else if m.kind == Kind::Ue4ss { "Other UE4SS mods" } else { "Other .pak mods" };
            if s != section {
                section = s;
                ui.add_space(6.0);
                ui.label(RichText::new(s).color(FAINT));
            }
            self.mod_row(ui, m, all_on);
        }
    }

    fn footer(&mut self, ui: &mut egui::Ui) {
        ui.add_space(6.0);
        if let Some(p) = &self.found {
            let name = p.zip.file_name().unwrap_or_default().to_string_lossy().into_owned();
            let zip = p.zip.clone();
            ui.horizontal_wrapped(|ui| {
                ui.colored_label(GREEN, format!("New in your Downloads: {name}"));
                if ui.button("Look at it").clicked() {
                    self.offer(&zip);
                }
            });
        }
        if let Some((t, c)) = &self.message {
            ui.colored_label(*c, t);
        }
        let Some(g) = self.game.clone() else { return };
        ui.horizontal_wrapped(|ui| {
            if ui.add_enabled(!self.running, egui::Button::new(RichText::new("Install package…").strong())).clicked()
                && let Some(p) = rfd::FileDialog::new().set_title("Choose a mod package").add_filter("Mod package", &["zip"]).set_directory(home("Downloads")).pick_file()
            {
                self.offer(&p);
            }
            if ui.add_enabled(!self.running && Game::last_install(&self.backups).is_some(), egui::Button::new("Undo last install")).clicked() {
                self.ask_undo = true;
            }
            ui.separator();
            if ui.button("Mods folder").clicked() {
                let r = open_folder(&g.mods_dir());
                self.check(r);
            }
            if ui.add_enabled(g.loader_log().is_file(), egui::Button::new("UE4SS log")).clicked() {
                let r = open_text(&g.loader_log());
                self.check(r);
            }
            if ui.button("Save all logs…").on_hover_text("One zip with logs, settings and the game's crash reports, for a bug report. They name the players you met.").clicked()
                && let Some(p) = rfd::FileDialog::new().set_title("Save the logs as").set_file_name("ItR2-logs.zip").set_directory(home("Desktop")).save_file()
            {
                let r = g.collect_logs(&p, &crash_dir()).map(|n| format!("{n} files saved in {}. Logs name the players you met.", p.display()));
                self.say(r);
            }
        });
        ui.add_space(4.0);
    }

    fn dialogs(&mut self, ctx: &egui::Context) {
        if let Some(p) = self.plan.clone() {
            let mut done = false;
            egui::Modal::new(egui::Id::unique("install")).show(ctx, |ui| {
                ui.set_width(420.0);
                ui.heading("Install this package?");
                ui.label(RichText::new(p.zip.file_name().unwrap_or_default().to_string_lossy()).color(FAINT));
                ui.add_space(6.0);
                for (id, now, new) in &p.mods {
                    let name = self.mods.iter().find(|m| m.id == *id).map_or(id.as_str(), |m| m.name.as_str());
                    ui.label(match now {
                        None => format!("{name} {new} (new)"),
                        Some(n) if n == new => format!("{name}: {new}, the same version as now"),
                        Some(n) if n.is_empty() || new.is_empty() => format!("{name}: update{}", if new.is_empty() { String::new() } else { format!(" to {new}") }),
                        Some(n) => format!("{name}: {n} to {new}"),
                    });
                }
                ui.add_space(6.0);
                let (a, r) = (p.count(&Action::Add), p.count(&Action::Replace));
                ui.label(format!("{a} new files, {r} replaced. The old ones are backed up, and your settings stay as they are."));
                if p.files.iter().any(|f| f.2 == Action::Replace && f.1.ends_with("/UE4SS.dll")) {
                    ui.colored_label(AMBER, "It also replaces UE4SS, the loader all UE4SS mods share.");
                }
                if p.left_out > 0 {
                    ui.label(RichText::new(format!("{} files in the zip belong to no mod and are left out.", p.left_out)).color(FAINT));
                }
                if p.older() {
                    ui.colored_label(AMBER, "Something in this package is older than what you have.");
                }
                ui.label(RichText::new("Mods are programs. Install only packages from people you trust.").small().color(FAINT));
                ui.add_space(8.0);
                ui.horizontal(|ui| {
                    if ui.add_enabled(!self.running && a + r > 0, egui::Button::new(RichText::new("Install").strong())).clicked() {
                        if let Some(g) = &self.game {
                            let res = g.install(&p, &self.backups).map(|()| format!("{} is installed. Your settings are kept.", p.zip.file_name().unwrap_or_default().to_string_lossy()));
                            self.say(res);
                            self.search_downloads();
                        }
                        done = true;
                    }
                    done |= ui.button("Cancel").clicked();
                    if a + r == 0 {
                        ui.label("All of it is installed already.");
                    }
                    if self.running {
                        ui.colored_label(AMBER, "Close the game first.");
                    }
                });
            });
            if done {
                self.plan = None;
            }
        }
        if self.ask_undo {
            let name = Game::last_install(&self.backups).map(|x| x.1).unwrap_or_default();
            egui::Modal::new(egui::Id::unique("undo")).show(ctx, |ui| {
                ui.set_width(380.0);
                ui.heading("Undo the last install?");
                ui.label(format!("The mods go back to how they were before {name}. Your settings stay as they are."));
                ui.add_space(8.0);
                ui.horizontal(|ui| {
                    if ui.add_enabled(!self.running, egui::Button::new("Undo it")).clicked() {
                        if let Some(g) = &self.game {
                            let r = g.undo(&self.backups).map(|n| format!("{n} was undone."));
                            self.say(r);
                        }
                        self.ask_undo = false;
                    }
                    if ui.button("Cancel").clicked() {
                        self.ask_undo = false;
                    }
                });
            });
        }
    }
}

impl App {
    /// `--shot`: the window's own picture, for checking it without a desktop capture.
    fn picture(&mut self, ctx: &egui::Context) {
        self.frames += 1;
        if self.shot.is_some() {
            ctx.request_repaint();
        }
        if self.frames == 120
            && let Some(path) = self.shot.clone()
        {
            let c = ctx.clone();
            ctx.request_screenshot(move |img| {
                let [w, h] = img.resolution();
                let data: Vec<u8> = img.pixels().iter().flat_map(|p| p.to_array()).collect();
                let ok = std::fs::File::create(&path).ok().and_then(|f| {
                    let mut e = png::Encoder::new(f, w as u32, h as u32);
                    e.set_color(png::ColorType::Rgba);
                    e.write_header().ok()?.write_image_data(&data).ok()
                });
                if ok.is_none() {
                    eprintln!("no picture written to {}", path.display());
                }
                c.send_viewport_cmd(egui::ViewportCommand::Close);
            });
        }
    }
}

impl eframe::App for App {
    fn ui(&mut self, ui: &mut egui::Ui, _: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        if self.refreshed.elapsed() > Duration::from_secs(2) {
            self.refresh();
        }
        ctx.request_repaint_after(Duration::from_secs(2));
        if let Some(r) = self.search.as_ref().and_then(|s| s.try_recv().ok()) {
            (self.found, self.search) = (r, None);
        } else if self.search.is_some() {
            ctx.request_repaint_after(Duration::from_millis(200));
        }
        self.queue.extend(ctx.input(|i| i.raw.dropped_files.iter().map(|f| f.path().to_path_buf()).collect::<Vec<_>>()));
        if self.plan.is_none() && !self.queue.is_empty() {
            let p = self.queue.remove(0);
            self.offer(&p);
        }
        let hover = ctx.input(|i| !i.raw.hovered_files.is_empty());
        egui::Panel::bottom("footer").show(ui, |ui| self.footer(ui));
        egui::CentralPanel::default().show(ui, |ui| {
            self.header(ui);
            if hover {
                ui.colored_label(GREEN, "Drop the mod zips to install them.");
            }
            egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| self.mod_list(ui));
        });
        self.dialogs(&ctx);
        self.picture(&ctx);
    }
}

fn main() -> eframe::Result {
    // For tests: --game <folder> [--backups <folder>] [--package <zip>] [--shot <png>] [--renderer wgpu]
    let args: Vec<String> = std::env::args().collect();
    let arg = |n: &str| args.iter().position(|a| a == n).and_then(|i| args.get(i + 1)).map(PathBuf::from);
    let game = match arg("--game") {
        Some(d) => Game::open(&d).ok(),
        None => std::fs::read_to_string(data_dir().join("game.txt")).ok().and_then(|d| Game::open(Path::new(d.trim())).ok()).or_else(|| core::find_game(&steam_dir()?)),
    };
    let mut app = App::new(game, arg("--backups").unwrap_or_else(|| data_dir().join("backups")));
    app.shot = arg("--shot");
    if let Some(p) = arg("--package") {
        app.offer(&p);
    }
    // OpenGL first; under Wine on some drivers (NVIDIA without a Mesa driver, 2026-12-22) glutin
    // finds no configuration and eframe panics before the window opens. Then the manager starts
    // itself again with wgpu (Vulkan or DX12; WGPU_BACKEND=vulkan picks one). A second try in
    // this process could not reuse the event loop eframe keeps per thread, so it is a new process.
    let wgpu = args.iter().position(|a| a == "--renderer").and_then(|i| args.get(i + 1)).is_some_and(|r| r == "wgpu");
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_inner_size([680.0, 620.0]).with_min_inner_size([520.0, 400.0]),
        renderer: if wgpu { eframe::Renderer::Wgpu } else { eframe::Renderer::Glow },
        ..Default::default()
    };
    if wgpu {
        return run(app, options);
    }
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run(app, options))) {
        Ok(Ok(())) => Ok(()),
        failed => {
            eprintln!("OpenGL didn't work ({}), trying Vulkan/DX12 instead", match &failed {
                Ok(Err(e)) => e.to_string(),
                _ => "it panicked".into(),
            });
            let me = std::env::current_exe().map_err(|e| eframe::Error::AppCreation(Box::new(e)))?;
            let status = std::process::Command::new(me).args(&args[1..]).args(["--renderer", "wgpu"]).status().map_err(|e| eframe::Error::AppCreation(Box::new(e)))?;
            std::process::exit(status.code().unwrap_or(1));
        }
    }
}

fn run(app: App, options: eframe::NativeOptions) -> eframe::Result {
    // For testing the fallback on a machine where OpenGL works.
    if options.renderer == eframe::Renderer::Glow && std::env::var_os("ITR2MM_TEST_NO_GL").is_some() {
        panic!("ITR2MM_TEST_NO_GL is set");
    }
    eframe::run_native("ItR2 Mod Manager", options, Box::new(|cc| {
        cc.egui_ctx.set_theme(egui::Theme::Dark);
        cc.egui_ctx.all_styles_mut(|s| {
            s.spacing.button_padding = egui::vec2(10.0, 5.0);
            s.spacing.item_spacing = egui::vec2(8.0, 6.0);
        });
        Ok(Box::new(app))
    }))
}
