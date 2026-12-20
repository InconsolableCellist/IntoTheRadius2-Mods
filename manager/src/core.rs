//! Everything the manager does to the game folder, without any window: finding the game, listing
//! mods, switching them, installing a package, undoing it, collecting logs.
//!
//! Zips of other people come in many shapes; `place` knows the usual ones (see MOD-PACKAGES.md).
//! Ours is the same zip a player can unzip and drag into the game folder by hand. It holds
//! no settings.txt, avatars.txt or mods.txt, so dragging it overwrites nobody's choices; each
//! mod is switched on by an `enabled.txt` in its own folder.

use anyhow::{Context, Result, anyhow, bail};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const WIN64: &str = "IntoTheRadius2/Binaries/Win64";
const UE4SS: &str = "IntoTheRadius2/Binaries/Win64/ue4ss";
const MODS: &str = "IntoTheRadius2/Binaries/Win64/ue4ss/Mods";
const PAKS: &str = "IntoTheRadius2/Content/Paks/~mods";
const LOGIC: &str = "IntoTheRadius2/Content/Paks/LogicMods";
const EXE: &str = "IntoTheRadius2-Win64-Shipping.exe";
/// UE4SS loads through this file; without it the game starts unmodded.
const LOADER: &str = "dwmapi.dll";
const LOADER_OFF: &str = "dwmapi.dll.off";
/// A package file larger than this is not one of ours.
const MAX_FILE: u64 = 1 << 30;
const MAX_FILES: usize = 5000;

#[derive(Clone, Debug)]
pub struct Game {
    pub dir: PathBuf,
}

/// `mod.json` in a mod's folder. Mods of other people have none; then the folder name serves.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
pub struct About {
    pub name: String,
    pub version: String,
    pub author: String,
    pub about: String,
    /// Files in the mod's folder; without them readme.* and settings.txt are looked for.
    pub readme: String,
    pub settings: String,
    /// More files that hold the player's choices: an update leaves them alone.
    pub keep: Vec<String>,
}

impl About {
    fn read(data: &[u8]) -> Option<About> {
        serde_json::from_slice(data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data)).ok()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Ue4ss,
    Pak,
}

#[derive(Clone, Debug)]
pub struct Mod {
    pub kind: Kind,
    /// The folder under `Mods`, or the pak's file name without extension.
    pub id: String,
    pub name: String,
    pub version: String,
    pub author: String,
    pub about: String,
    pub enabled: bool,
    /// It has a mod.json, or is one of ours from before there was one.
    pub known: bool,
    pub readme: Option<PathBuf>,
    pub settings: Option<PathBuf>,
    pub log: Option<PathBuf>,
    pub folder: PathBuf,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    Add,
    Replace,
    /// The file is the player's own: the one that is there stays.
    Keep,
    Same,
}

#[derive(Clone, Debug)]
pub struct Plan {
    pub zip: PathBuf,
    /// (name in the zip, path under the game folder, what happens)
    pub files: Vec<(String, String, Action)>,
    /// (mod, version now, version in the package)
    pub mods: Vec<(String, Option<String>, String)>,
    /// Files in the zip that belong to no mod, and are left out.
    pub left_out: usize,
}

impl Plan {
    pub fn count(&self, a: &Action) -> usize {
        self.files.iter().filter(|f| f.2 == *a).count()
    }
    /// A mod in the package older than the one installed.
    pub fn older(&self) -> bool {
        self.mods.iter().any(|(_, now, new)| now.as_deref().is_some_and(|n| !version_key(new).is_empty() && version_key(new) < version_key(n)))
    }
    pub fn newer(&self) -> bool {
        self.mods.iter().any(|(_, now, new)| now.as_deref().is_none_or(|n| version_key(new) > version_key(n)))
    }
}

#[derive(Serialize, Deserialize, Default)]
struct Journal {
    package: String,
    replaced: Vec<String>,
    added: Vec<String>,
}

pub fn version_key(v: &str) -> Vec<u64> {
    v.split(|c: char| !c.is_ascii_digit()).filter(|s| !s.is_empty()).map(|s| s.parse().unwrap_or(0)).collect()
}

/// The `"..."` values of a key in a Valve .vdf file.
fn vdf_values(text: &str, key: &str) -> Vec<String> {
    text.lines()
        .filter_map(|l| {
            let mut parts = l.trim().split('"').filter(|s| !s.trim().is_empty());
            (parts.next()?.eq_ignore_ascii_case(key)).then(|| parts.next().map(|v| v.replace("\\\\", "\\")))?
        })
        .collect()
}

/// The game in any of Steam's library folders.
pub fn find_game(steam: &Path) -> Option<Game> {
    let text = fs::read_to_string(steam.join("steamapps/libraryfolders.vdf")).unwrap_or_default();
    let mut libs = vec![steam.to_path_buf()];
    libs.extend(vdf_values(&text, "path").into_iter().map(PathBuf::from));
    libs.iter().find_map(|l| Game::open(&l.join("steamapps/common/IntoTheRadius2")).ok())
}

impl Game {
    /// Takes the game's folder, or one just inside or around it.
    pub fn open(dir: &Path) -> Result<Game> {
        for d in [dir.to_path_buf(), dir.join("IntoTheRadius2")].into_iter().chain(dir.ancestors().skip(1).map(Path::to_path_buf)) {
            if d.join(WIN64).join(EXE).is_file() {
                return Ok(Game { dir: d });
            }
        }
        bail!("{} is not the Into the Radius 2 folder", dir.display())
    }

    pub fn path(&self, rel: &str) -> PathBuf {
        self.dir.join(rel)
    }
    pub fn mods_dir(&self) -> PathBuf {
        self.path(MODS)
    }
    pub fn loader_log(&self) -> PathBuf {
        self.path(UE4SS).join("UE4SS.log")
    }

    /// `None`: UE4SS is not installed at all.
    pub fn mods_on(&self) -> Option<bool> {
        let w = self.path(WIN64);
        if w.join(LOADER).is_file() { Some(true) } else if w.join(LOADER_OFF).is_file() { Some(false) } else { None }
    }
    pub fn set_mods_on(&self, on: bool) -> Result<()> {
        let w = self.path(WIN64);
        let (from, to) = if on { (LOADER_OFF, LOADER) } else { (LOADER, LOADER_OFF) };
        if !w.join(from).is_file() {
            bail!("{from} is missing: install a package first");
        }
        // A stale one under the other name would stop the rename.
        let _ = fs::remove_file(w.join(to));
        fs::rename(w.join(from), w.join(to)).with_context(|| format!("renaming {from}"))
    }

    fn mods_txt(&self) -> String {
        fs::read_to_string(self.mods_dir().join("mods.txt")).unwrap_or_default()
    }

    pub fn list(&self) -> Vec<Mod> {
        let mut out = Vec::new();
        let txt = self.mods_txt();
        for e in fs::read_dir(self.mods_dir()).into_iter().flatten().flatten() {
            let (folder, id) = (e.path(), e.file_name().to_string_lossy().into_owned());
            let lua = folder.join("Scripts/main.lua");
            if id.eq_ignore_ascii_case("shared") || !(lua.is_file() || folder.join("dlls/main.dll").is_file()) {
                continue;
            }
            let json = fs::read(folder.join("mod.json")).ok().and_then(|b| About::read(&b));
            let known = json.is_some() || id.starts_with("ItR2");
            let a = json.unwrap_or_default();
            let code = fs::read(&lua).map(|b| String::from_utf8_lossy(&b).into_owned()).unwrap_or_default();
            let version = if a.version.is_empty() { lua_version(&code).unwrap_or_default() } else { a.version };
            let about = if a.about.is_empty() { lua_about(&code, &id).unwrap_or_default() } else { a.about };
            let settings = in_folder(&folder, if a.settings.is_empty() { "settings.txt" } else { &a.settings });
            let readme = in_folder(&folder, &a.readme).or_else(|| find_readme(&folder));
            out.push(Mod {
                kind: Kind::Ue4ss,
                name: if a.name.is_empty() { id.clone() } else { a.name },
                version,
                author: a.author,
                about,
                enabled: folder.join("enabled.txt").is_file() || mods_txt_state(&txt, &id) == Some(true),
                known,
                readme,
                settings,
                log: newest(&folder, |n| n.starts_with("session-") && n.ends_with(".md")),
                folder,
                id,
            });
        }
        for dir in [PAKS, LOGIC] {
            let mut paks: BTreeMap<String, bool> = BTreeMap::new();
            for e in fs::read_dir(self.path(dir)).into_iter().flatten().flatten() {
                let n = e.file_name().to_string_lossy().into_owned();
                // The avatars' own paks belong to the avatar mod.
                if n.contains("-ItR2Avatar") {
                    continue;
                }
                if let Some(stem) = n.strip_suffix(".pak") {
                    paks.insert(stem.into(), true);
                } else if let Some(stem) = n.strip_suffix(".pak.off") {
                    paks.entry(stem.into()).or_insert(false);
                }
            }
            for (id, enabled) in paks {
                out.push(Mod {
                    kind: Kind::Pak, name: id.clone(), version: String::new(), author: String::new(), about: String::new(), enabled, known: false,
                    readme: None, settings: None, log: None, folder: self.path(dir), id,
                });
            }
        }
        out.sort_by_key(|m| (!m.known, m.kind == Kind::Pak, m.name.to_lowercase()));
        out
    }

    pub fn set_enabled(&self, m: &Mod, on: bool) -> Result<()> {
        if m.kind == Kind::Pak {
            for ext in ["pak", "ucas", "utoc"] {
                let (a, b) = (m.folder.join(format!("{}.{ext}", m.id)), m.folder.join(format!("{}.{ext}.off", m.id)));
                let (from, to) = if on { (b, a) } else { (a, b) };
                if from.is_file() {
                    fs::rename(&from, &to).with_context(|| format!("renaming {}", from.display()))?;
                }
            }
            return Ok(());
        }
        // UE4SS starts a mod that either file names, so both have to agree. Only a line that is
        // already there is changed; the order and everybody else's lines stay.
        let flag = m.folder.join("enabled.txt");
        let path = self.mods_dir().join("mods.txt");
        let txt = self.mods_txt();
        if let Some(new) = mods_txt_set(&txt, &m.id, on)
            && new != txt {
                write_whole(&path, new.as_bytes())?;
            }
        if on {
            fs::write(&flag, "").with_context(|| format!("writing {}", flag.display()))?;
        } else if flag.is_file() {
            fs::remove_file(&flag).with_context(|| format!("removing {}", flag.display()))?;
        }
        Ok(())
    }

    /// What installing this zip would do. Nothing is written.
    pub fn plan(&self, zip: &Path) -> Result<Plan> {
        let mut z = zip::ZipArchive::new(fs::File::open(zip).with_context(|| format!("opening {}", zip.display()))?).context("this is not a zip file")?;
        if z.len() > MAX_FILES {
            bail!("too many files for a mod package");
        }
        let mut names = Vec::new();
        for i in 0..z.len() {
            let f = z.by_index(i)?;
            if !f.is_dir() {
                names.push(f.name()?.into_owned());
            }
        }
        let stem = zip.file_stem().unwrap_or_default().to_string_lossy().into_owned();
        let placed = places(&names, &stem)?;
        let left_out = names.len() - placed.len();
        if placed.is_empty() {
            bail!("no mod for this game was found in the zip");
        }

        let mut data: BTreeMap<&str, Vec<u8>> = BTreeMap::new();
        for (name, rel) in &placed {
            let f = z.by_name(name)?;
            if f.size() > MAX_FILE {
                bail!("{name} is too large for a mod package");
            }
            let mut d = Vec::new();
            f.take(MAX_FILE).read_to_end(&mut d).with_context(|| format!("reading {name}"))?;
            data.insert(rel, d);
        }

        // Which mods these are, and which of their files are the player's.
        let mut mods = Vec::new();
        let mut keep: Vec<String> = Vec::new();
        let mut switch_on = Vec::new();
        let zip_txt = data.get(format!("{MODS}/mods.txt").as_str()).map(|d| String::from_utf8_lossy(d).into_owned()).unwrap_or_default();
        let ids: BTreeSet<String> = data.keys().filter_map(|r| mod_of(r)).collect();
        for id in ids {
            let dir = format!("{MODS}/{id}");
            let version = |json: Option<Vec<u8>>, lua: Option<Vec<u8>>, keep: &mut Vec<String>| {
                let a = json.and_then(|j| About::read(&j)).unwrap_or_default();
                keep.extend(a.keep.iter().map(|k| format!("{dir}/{}", k.replace('\\', "/")).to_ascii_lowercase()));
                if a.version.is_empty() { lua.and_then(|l| lua_version(&String::from_utf8_lossy(&l))).unwrap_or_default() } else { a.version }
            };
            let (json, lua, dll) = (format!("{dir}/mod.json"), format!("{dir}/Scripts/main.lua"), format!("{dir}/dlls/main.dll"));
            let there = self.path(&lua).is_file() || self.path(&dll).is_file();
            let now = version(fs::read(self.path(&json)).ok(), fs::read(self.path(&lua)).ok(), &mut keep);
            let new = version(data.get(json.as_str()).cloned(), data.get(lua.as_str()).cloned(), &mut keep);
            // A new mod that nothing switches on would sit there doing nothing.
            let flag = format!("{dir}/enabled.txt");
            let txt = self.mods_txt();
            if !there && !data.contains_key(flag.as_str()) && mods_txt_state(&txt, &id).is_none() && mods_txt_state(&zip_txt, &id).is_none_or(|on| on && !txt.is_empty()) {
                switch_on.push((String::new(), flag, Action::Add));
            }
            mods.push((id, there.then_some(now), new));
        }

        let mut files = Vec::new();
        for (name, rel) in &placed {
            let new = &data[rel.as_str()];
            let mut rel = rel.clone();
            let mut off = false;
            // All mods off: the loader is updated under the name it has then.
            if rel == format!("{WIN64}/{LOADER}") && self.mods_on() == Some(false) {
                rel = format!("{WIN64}/{LOADER_OFF}");
            } else if rel.ends_with("/enabled.txt") {
                off = self.was_off(&rel); // A mod that was switched off stays off.
            }
            let action = match fs::read(self.path(&rel)) {
                Ok(old) if old == *new => Action::Same,
                Ok(_) if players_own(&rel) || keep.contains(&rel.to_ascii_lowercase()) => Action::Keep,
                Ok(_) => Action::Replace,
                Err(_) if off => Action::Keep,
                Err(_) => Action::Add,
            };
            files.push((name.clone(), rel, action));
        }
        files.extend(switch_on);
        Ok(Plan { zip: zip.into(), files, mods, left_out })
    }

    fn was_off(&self, flag: &str) -> bool {
        let folder = self.path(flag.trim_end_matches("/enabled.txt"));
        let id = folder.file_name().unwrap_or_default().to_string_lossy().into_owned();
        // Installed, with no flag, and mods.txt does not switch it on either.
        (folder.join("Scripts/main.lua").is_file() || folder.join("dlls/main.dll").is_file()) && mods_txt_state(&self.mods_txt(), &id) != Some(true)
    }

    /// Writes the package, after saving every file it replaces under `backups`. If anything
    /// fails on the way, what was written is taken back.
    pub fn install(&self, plan: &Plan, backups: &Path) -> Result<()> {
        let stamp = SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis();
        let dir = backups.join(format!("{stamp}"));
        fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
        let mut j = Journal { package: plan.zip.file_name().unwrap_or_default().to_string_lossy().into_owned(), ..Default::default() };
        for (_, rel, a) in &plan.files {
            match a {
                Action::Replace => {
                    let to = dir.join("files").join(rel);
                    fs::create_dir_all(to.parent().context("no parent")?)?;
                    fs::copy(self.path(rel), &to).with_context(|| format!("backing up {rel}"))?;
                    j.replaced.push(rel.clone());
                }
                Action::Add => j.added.push(rel.clone()),
                _ => {}
            }
        }
        // Written before the first change, so that a crash half way can be undone as well.
        fs::write(dir.join("install.json"), serde_json::to_vec_pretty(&j)?)?;
        if let Err(e) = self.write_files(plan) {
            let back = self.undo_one(&dir);
            return Err(match back {
                Ok(_) => e.context("nothing was changed"),
                Err(b) => anyhow!("{e:#}; putting the old files back failed too: {b:#}. They are in {}", dir.display()),
            });
        }
        prune(backups, 5);
        Ok(())
    }

    fn write_files(&self, plan: &Plan) -> Result<()> {
        let mut z = zip::ZipArchive::new(fs::File::open(&plan.zip)?)?;
        for (name, rel, a) in &plan.files {
            if matches!(a, Action::Add | Action::Replace) {
                let mut data = Vec::new();
                // No name: the empty enabled.txt that the zip did not bring.
                if !name.is_empty() {
                    z.by_name(name)?.take(MAX_FILE).read_to_end(&mut data).with_context(|| format!("reading {name}"))?;
                }
                let to = self.path(rel);
                fs::create_dir_all(to.parent().context("no parent")?)?;
                write_whole(&to, &data)?;
            }
        }
        Ok(())
    }

    /// The package the last install came from, if it can be undone.
    pub fn last_install(backups: &Path) -> Option<(PathBuf, String)> {
        let dir = backup_dirs(backups).pop()?;
        let j: Journal = serde_json::from_slice(&fs::read(dir.join("install.json")).ok()?).ok()?;
        Some((dir, j.package))
    }
    pub fn undo(&self, backups: &Path) -> Result<String> {
        let (dir, name) = Game::last_install(backups).context("there is nothing to undo")?;
        self.undo_one(&dir)?;
        Ok(name)
    }
    fn undo_one(&self, dir: &Path) -> Result<()> {
        let j: Journal = serde_json::from_slice(&fs::read(dir.join("install.json"))?)?;
        for rel in &j.replaced {
            let old = fs::read(dir.join("files").join(rel)).with_context(|| format!("reading the backup of {rel}"))?;
            // A file that never changed needs no writing: it may be the one that is locked.
            if fs::read(self.path(rel)).ok().as_ref() != Some(&old) {
                write_whole(&self.path(rel), &old)?;
            }
        }
        for rel in &j.added {
            let p = self.path(rel);
            if p.is_file() {
                fs::remove_file(&p).with_context(|| format!("removing {rel}"))?;
            }
        }
        fs::remove_dir_all(dir).with_context(|| format!("removing {}", dir.display()))
    }

    /// The newest logs, settings, crash reports and the list of mods in one zip, for a bug report.
    /// `crashes` is the folder the game itself keeps its crash reports in.
    pub fn collect_logs(&self, to: &Path, crashes: &Path) -> Result<usize> {
        let mut z = zip::ZipWriter::new(fs::File::create(to).with_context(|| format!("creating {}", to.display()))?);
        let opt = zip::write::SimpleFileOptions::default();
        let mut n = 0;
        let mut add = |name: String, data: &[u8]| -> Result<()> {
            z.start_file(name, opt)?;
            z.write_all(data)?;
            n += 1;
            Ok(())
        };
        let mods = self.list();
        let mut text = format!("All mods: {}\r\n", match self.mods_on() { Some(true) => "on", Some(false) => "off", None => "UE4SS not installed" });
        for m in &mods {
            text += &format!("{} {} ({}): {}\r\n", m.name, m.version, m.id, if m.enabled { "on" } else { "off" });
        }
        add("mods.txt".into(), text.as_bytes())?;
        if let Ok(d) = fs::read(self.loader_log()) {
            add("UE4SS.log".into(), &d)?;
        }
        for m in mods.iter().filter(|m| m.kind == Kind::Ue4ss && m.known) {
            let mut names: Vec<_> = fs::read_dir(&m.folder)?.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect();
            names.sort();
            let sessions: Vec<_> = names.iter().filter(|n| n.starts_with("session-")).rev().take(3).cloned().collect();
            for f in names.iter().filter(|n| ["status.md", "settings.txt", "avatars.txt"].contains(&n.as_str())).chain(&sessions) {
                add(format!("{}/{f}", m.id), &fs::read(m.folder.join(f))?)?;
            }
        }
        // A crash leaves nothing in the logs: only these say in which program it happened.
        for d in newest_first(crashes, |n| n.starts_with("UECC-")).into_iter().take(5) {
            let dir = d.file_name().unwrap_or_default().to_string_lossy().into_owned();
            for f in ["CrashContext.runtime-xml", "UEMinidump.dmp"] {
                if let Ok(data) = fs::read(d.join(f)) {
                    let data = if f.ends_with("xml") { without_ids(&String::from_utf8_lossy(&data)).into_bytes() } else { data };
                    add(format!("crashes/{dir}/{f}"), &data)?;
                }
            }
        }
        for d in newest_first(&self.path(UE4SS), |n| n.ends_with(".dmp")).into_iter().take(3) {
            add(format!("crashes/{}", d.file_name().unwrap_or_default().to_string_lossy()), &fs::read(&d)?)?;
        }
        z.finish()?;
        Ok(n)
    }
}

/// Files a package never replaces: they hold what the player chose.
fn players_own(rel: &str) -> bool {
    let n = rel.rsplit('/').next().unwrap_or_default().to_ascii_lowercase();
    ["settings.txt", "avatars.txt", "mods.txt", "ue4ss-settings.ini", "enabled.txt"].contains(&n.as_str())
}

/// Where the zip's files go, as (name in the zip, path under the game folder). Files that belong
/// to no mod are not in it; a path that points out of the zip is an error.
fn places(names: &[String], stem: &str) -> Result<Vec<(String, String)>> {
    let split = |n: &str| n.split(['/', '\\']).map(str::to_owned).collect::<Vec<_>>();
    for n in names {
        if split(n).iter().any(|p| p.is_empty() || p.contains(':') || p.ends_with(['.', ' '])) {
            bail!("the zip has an unsafe path: {n}");
        }
    }
    // Mods packed as a bare folder, or with no folder at all: where Scripts\main.lua is.
    let mut roots: Vec<Vec<String>> = Vec::new();
    for p in names.iter().map(|n| split(n)).filter(|p| known_place(p).is_none()) {
        if let [root @ .., a, b] = &p[..]
            && ((a.eq_ignore_ascii_case("Scripts") && b.eq_ignore_ascii_case("main.lua")) || (a.eq_ignore_ascii_case("dlls") && b.eq_ignore_ascii_case("main.dll")))
            && !roots.iter().any(|r| r == root)
        {
            roots.push(root.to_vec());
        }
    }
    let mut out: Vec<(String, String)> = Vec::new();
    for n in names {
        let p = split(n);
        let rel = known_place(&p).or_else(|| {
            let root = roots.iter().filter(|r| p.starts_with(r)).max_by_key(|r| r.len())?;
            let id = root.last().cloned().unwrap_or_else(|| id_from(stem));
            Some(format!("{MODS}/{id}/{}", p[root.len()..].join("/")))
        });
        let rel = rel.or_else(|| {
            let f = p.last()?;
            [".pak", ".ucas", ".utoc"].iter().any(|e| f.to_ascii_lowercase().ends_with(e)).then(|| format!("{PAKS}/{f}"))
        });
        if let Some(rel) = rel {
            if out.iter().any(|o| o.1.eq_ignore_ascii_case(&rel)) {
                bail!("the zip has several files for {rel}. It may hold versions to choose from: unpack it and zip the one you want");
            }
            out.push((n.clone(), rel));
        }
    }
    // The loader's two halves belong together: one without the other may not start.
    let loader = [format!("{WIN64}/{LOADER}"), format!("{UE4SS}/UE4SS.dll")];
    if !loader.iter().all(|l| out.iter().any(|o| o.1.eq_ignore_ascii_case(l))) {
        out.retain(|o| !loader.iter().any(|l| o.1.eq_ignore_ascii_case(l)));
    }
    // A read-me beside the only mod belongs to it.
    let ids: BTreeSet<String> = out.iter().filter_map(|o| mod_of(&o.1)).collect();
    if let Some(id) = ids.first().filter(|_| ids.len() == 1) {
        let dir = format!("{MODS}/{id}/");
        if !out.iter().any(|o| o.1.strip_prefix(&dir).is_some_and(is_readme)) {
            let beside = names.iter().find(|n| is_readme(split(n).last().map_or("", |f| f.as_str())) && !out.iter().any(|o| o.0 == **n));
            if let Some(n) = beside {
                out.push((n.clone(), format!("{dir}{}", split(n).last().cloned().unwrap_or_default())));
            }
        }
    }
    Ok(out)
}

/// The place of a file whose path in the zip names one of the game's mod folders.
fn known_place(p: &[String]) -> Option<String> {
    let at = |n: &str| p.iter().position(|x| x.eq_ignore_ascii_case(n)).filter(|i| i + 1 < p.len());
    for (n, to) in [("~mods", PAKS), ("LogicMods", LOGIC)] {
        if let Some(i) = at(n) {
            return Some(format!("{to}/{}", p[i + 1..].join("/")));
        }
    }
    for (n, to) in [("Mods", MODS), ("ue4ss", UE4SS)] {
        if let Some(i) = at(n) {
            return Some(format!("{to}/{}", p[i + 1..].join("/")));
        }
    }
    p.last()?.eq_ignore_ascii_case(LOADER).then(|| format!("{WIN64}/{LOADER}"))
}

/// The mod a path makes: the folder that holds Scripts\main.lua or dlls\main.dll.
fn mod_of(rel: &str) -> Option<String> {
    let (id, file) = rel.strip_prefix(MODS)?.strip_prefix('/')?.split_once('/')?;
    ["scripts/main.lua", "dlls/main.dll"].contains(&file.to_ascii_lowercase().as_str()).then(|| id.to_owned())
}

/// A folder name from a zip's name: "Cool Mod-12-1-0" and "Cool Mod v1.0" are "Cool Mod".
fn id_from(stem: &str) -> String {
    let b = stem.as_bytes();
    let end = (1..b.len()).find(|&i| {
        let rest = stem.get(i + 1..).unwrap_or_default();
        b"-_ (".contains(&b[i]) && rest.strip_prefix(['v', 'V']).unwrap_or(rest).starts_with(|c: char| c.is_ascii_digit())
    });
    stem[..end.unwrap_or(b.len())].trim().to_owned()
}

fn is_readme(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    n.starts_with("readme") && (n == "readme" || n.ends_with(".md") || n.ends_with(".txt"))
}
fn find_readme(folder: &Path) -> Option<PathBuf> {
    let mut v: Vec<_> = fs::read_dir(folder).ok()?.flatten().filter(|e| is_readme(&e.file_name().to_string_lossy())).map(|e| e.path()).collect();
    v.sort();
    v.into_iter().next()
}
/// A file a mod.json names, if it is there and inside the mod's folder.
fn in_folder(folder: &Path, name: &str) -> Option<PathBuf> {
    let inside = !name.is_empty() && Path::new(name).components().all(|c| matches!(c, std::path::Component::Normal(_)));
    Some(folder.join(name)).filter(|p| inside && p.is_file())
}

/// `local VERSION = "1.2.3"` in a mod's main.lua, or `local NAME, VERSION = "Torch", "1.2.3"`.
fn lua_version(text: &str) -> Option<String> {
    text.lines().find_map(|l| {
        let l = l.trim();
        let (names, values) = l.strip_prefix("local ").unwrap_or(l).split_once('=')?;
        let i = names.split(',').position(|n| n.trim() == "VERSION")?;
        let v = values.split("--").next()?.split(',').nth(i)?.trim();
        let v = v.strip_prefix(['"', '\''])?.strip_suffix(['"', '\''])?;
        Some(v.to_owned())
    })
}
/// What the mod says of itself in its first line: `-- Torch: lights the way`.
fn lua_about(text: &str, id: &str) -> Option<String> {
    let l = text.lines().next()?.trim_start_matches(['\u{feff}', '-', ' ']);
    Some(l.strip_prefix(id)?.strip_prefix(':')?.trim().to_owned())
}

fn mods_txt_line(l: &str) -> Option<(&str, bool)> {
    let (n, v) = l.split_once(':')?;
    (!l.contains(';')).then(|| (n.trim(), v.trim().starts_with('1')))
}
fn mods_txt_state(text: &str, id: &str) -> Option<bool> {
    text.lines().filter_map(mods_txt_line).find(|(n, _)| n.eq_ignore_ascii_case(id)).map(|x| x.1)
}
/// The text with this mod's line changed, or `None` when it has no line.
fn mods_txt_set(text: &str, id: &str, on: bool) -> Option<String> {
    let mut found = false;
    let out = text
        .split_inclusive('\n')
        .map(|l| match mods_txt_line(l) {
            Some((n, _)) if n.eq_ignore_ascii_case(id) => {
                found = true;
                let end = &l[l.trim_end_matches(['\r', '\n']).len()..];
                format!("{n} : {}{end}", u8::from(on))
            }
            _ => l.to_owned(),
        })
        .collect();
    found.then_some(out)
}

/// Written beside the target and moved over it: never half a file.
fn write_whole(to: &Path, data: &[u8]) -> Result<()> {
    let tmp = to.with_file_name(format!("{}.new", to.file_name().unwrap_or_default().to_string_lossy()));
    fs::write(&tmp, data).and_then(|()| fs::rename(&tmp, to)).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        anyhow!("writing {}: {e}", to.display())
    })
}

fn newest(dir: &Path, want: impl Fn(&str) -> bool) -> Option<PathBuf> {
    newest_first(dir, want).into_iter().next()
}
fn newest_first(dir: &Path, want: impl Fn(&str) -> bool) -> Vec<PathBuf> {
    let mut v: Vec<_> = fs::read_dir(dir).into_iter().flatten().flatten().filter(|e| want(&e.file_name().to_string_lossy())).collect();
    v.sort_by_key(|e| std::cmp::Reverse(e.metadata().and_then(|m| m.modified()).ok()));
    v.into_iter().map(|e| e.path()).collect()
}

/// A crash report without what identifies the PC and its accounts.
fn without_ids(xml: &str) -> String {
    let ids = ["MachineId", "LoginId", "EpicAccountId", "UserName", "ComputerName"];
    xml.split_inclusive('\n').filter(|l| !ids.iter().any(|i| l.trim_start().starts_with(&format!("<{i}>")))).collect()
}

fn backup_dirs(backups: &Path) -> Vec<PathBuf> {
    let mut v: Vec<_> = fs::read_dir(backups).into_iter().flatten().flatten().map(|e| e.path()).filter(|p| p.join("install.json").is_file()).collect();
    v.sort();
    v
}
fn prune(backups: &Path, keep: usize) {
    let v = backup_dirs(backups);
    for d in &v[..v.len().saturating_sub(keep)] {
        let _ = fs::remove_dir_all(d);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Tmp(PathBuf);
    impl Drop for Tmp {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }
    fn put(p: PathBuf, text: &str) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
    }
    fn game(tag: &str) -> (Tmp, Game) {
        let t = std::env::temp_dir().join(format!("itr2mm-{}-{tag}", std::process::id()));
        let _ = fs::remove_dir_all(&t);
        put(t.join("g").join(WIN64).join(EXE), "");
        (Tmp(t.clone()), Game { dir: t.join("g") })
    }
    fn zip_of(t: &Tmp, name: &str, files: &[(&str, &str)]) -> PathBuf {
        let p = t.0.join(name);
        let mut z = zip::ZipWriter::new(fs::File::create(&p).unwrap());
        for (n, d) in files {
            z.start_file(*n, zip::write::SimpleFileOptions::default()).unwrap();
            z.write_all(d.as_bytes()).unwrap();
        }
        z.finish().unwrap();
        p
    }
    fn package(t: &Tmp, v: &str) -> PathBuf {
        let lua = format!("local VERSION = \"{v}\"\n");
        let m = format!("ItR2Mods/{MODS}/A");
        zip_of(t, &format!("p{v}.zip"), &[
            ("ItR2Mods/README.txt", "x"), (&format!("ItR2Mods/{WIN64}/dwmapi.dll"), v), (&format!("ItR2Mods/{UE4SS}/UE4SS.dll"), v), (&format!("ItR2Mods/{UE4SS}/UE4SS-settings.ini"), "theirs"),
            (&format!("{m}/Scripts/main.lua"), &lua), (&format!("{m}/enabled.txt"), ""), (&format!("{m}/settings.txt"), "default"),
        ])
    }
    fn read(g: &Game, rel: &str) -> String {
        fs::read_to_string(g.path(rel)).unwrap()
    }

    #[test]
    fn install_update_keep_settings_and_undo() {
        let (t, g) = game("install");
        let b = t.0.join("b");
        g.install(&g.plan(&package(&t, "1.0.0")).unwrap(), &b).unwrap();
        assert_eq!(g.mods_on(), Some(true));
        let m = g.list().remove(0);
        assert_eq!((m.id.as_str(), m.version.as_str(), m.enabled), ("A", "1.0.0", true));
        put(g.mods_dir().join("A/settings.txt"), "mine");
        put(g.mods_dir().join("mods.txt"), "Other : 1\r\n");
        let p = g.plan(&package(&t, "1.1.0")).unwrap();
        assert!(p.newer() && !p.older());
        g.install(&p, &b).unwrap();
        assert_eq!(read(&g, &format!("{MODS}/A/settings.txt")), "mine");
        assert_eq!(read(&g, &format!("{MODS}/mods.txt")), "Other : 1\r\n");
        assert_eq!(g.list()[0].version, "1.1.0");
        assert!(g.plan(&package(&t, "1.0.0")).unwrap().older());
        assert_eq!(g.undo(&b).unwrap(), "p1.1.0.zip");
        assert_eq!(g.list()[0].version, "1.0.0");
        assert_eq!(read(&g, &format!("{MODS}/A/settings.txt")), "mine");
        g.undo(&b).unwrap();
        assert_eq!(g.mods_on(), None);
        assert!(g.undo(&b).is_err());
    }

    #[test]
    fn what_is_off_stays_off_after_an_update() {
        let (t, g) = game("off");
        let b = t.0.join("b");
        g.install(&g.plan(&package(&t, "1.0.0")).unwrap(), &b).unwrap();
        put(g.mods_dir().join("mods.txt"), "; a comment\r\nOther : 1\r\nA : 1\r\n");
        g.set_enabled(&g.list()[0], false).unwrap();
        g.set_mods_on(false).unwrap();
        assert_eq!(read(&g, &format!("{MODS}/mods.txt")), "; a comment\r\nOther : 1\r\nA : 0\r\n");
        g.install(&g.plan(&package(&t, "1.1.0")).unwrap(), &b).unwrap();
        assert_eq!((g.mods_on(), g.list()[0].enabled, g.list()[0].version.as_str()), (Some(false), false, "1.1.0"));
        g.set_mods_on(true).unwrap();
        assert_eq!(read(&g, &format!("{WIN64}/dwmapi.dll")), "1.1.0");
        g.set_enabled(&g.list()[0], true).unwrap();
        assert!(g.list()[0].enabled);
    }

    #[test]
    fn zips_cannot_write_elsewhere() {
        let (t, g) = game("unsafe");
        for bad in ["IntoTheRadius2/../../evil.txt", "/IntoTheRadius2/x", "C:/IntoTheRadius2/x", "IntoTheRadius2\\..\\x", "IntoTheRadius2/Binaries/Win64/evil.exe",
            "IntoTheRadius2/Binaries/Win64/ue4ss/Mods/A./x"] {
            assert!(g.plan(&zip_of(&t, "bad.zip", &[(bad, "x")])).is_err(), "{bad}");
        }
        let p = g.plan(&zip_of(&t, "pak.zip", &[("IntoTheRadius2/Content/Paks/pakchunk0.pak", "x")])).unwrap();
        assert_eq!(p.files[0].1, format!("{PAKS}/pakchunk0.pak"), "never over the game's own");
        assert!(g.plan(&zip_of(&t, "none.zip", &[("readme.txt", "x")])).is_err());
    }

    #[test]
    fn a_failed_install_puts_everything_back() {
        let (t, g) = game("fail");
        let b = t.0.join("b");
        g.install(&g.plan(&package(&t, "1.0.0")).unwrap(), &b).unwrap();
        let p = g.plan(&package(&t, "1.1.0")).unwrap();
        // The target of one file is blocked by a folder of the temporary name.
        fs::create_dir_all(g.mods_dir().join("A/Scripts/main.lua.new/x")).unwrap();
        assert!(g.install(&p, &b).is_err());
        assert_eq!(read(&g, &format!("{WIN64}/dwmapi.dll")), "1.0.0");
        assert_eq!(Game::last_install(&b).unwrap().1, "p1.0.0.zip");
    }

    #[test]
    fn paks_are_switched_by_name_and_the_game_is_found() {
        let (t, g) = game("paks");
        for e in ["pak", "ucas", "utoc"] {
            put(g.path(PAKS).join(format!("Nice.{e}")), "");
            put(g.path(PAKS).join(format!("pakchunk101-ItR2Avatar-Rex.{e}")), "");
        }
        assert_eq!(g.list().len(), 1);
        g.set_enabled(&g.list()[0], false).unwrap();
        assert!(!g.list()[0].enabled && !g.path(PAKS).join("Nice.ucas").exists());
        g.set_enabled(&g.list()[0], true).unwrap();
        assert!(g.list()[0].enabled);
        assert_eq!(Game::open(&g.path(PAKS)).unwrap().dir, g.dir);
        let steam = t.0.join("steam");
        let lib = t.0.join("lib");
        put(steam.join("steamapps/libraryfolders.vdf"), &format!("\"libraryfolders\"\n{{\n\"1\"\n{{\n\t\"path\"\t\t\"{}\"\n}}\n}}", lib.display().to_string().replace('\\', "\\\\")));
        put(lib.join("steamapps/common/IntoTheRadius2").join(WIN64).join(EXE), "");
        assert_eq!(find_game(&steam).unwrap().dir, lib.join("steamapps/common/IntoTheRadius2"));
    }

    #[test]
    fn logs_are_collected() {
        let (t, g) = game("logs");
        g.install(&g.plan(&package(&t, "1.0.0")).unwrap(), &t.0.join("b")).unwrap();
        put(g.mods_dir().join("A/mod.json"), r#"{"name":"The A mod","version":"2.0"}"#);
        put(g.mods_dir().join("A/session-1.md"), "log");
        put(g.loader_log(), "log");
        assert_eq!(g.list()[0].name, "The A mod");
        let c = t.0.join("Crashes");
        put(c.join("UECC-Windows-1/CrashContext.runtime-xml"), "<a>\n\t<LoginId>secret</LoginId>\n\t<ErrorMessage>bad</ErrorMessage>\n</a>\n");
        put(c.join("UECC-Windows-1/UEMinidump.dmp"), "d");
        assert_eq!(g.collect_logs(&t.0.join("logs.zip"), &c).unwrap(), 6);
        let mut z = zip::ZipArchive::new(fs::File::open(t.0.join("logs.zip")).unwrap()).unwrap();
        let mut x = String::new();
        z.by_name("crashes/UECC-Windows-1/CrashContext.runtime-xml").unwrap().read_to_string(&mut x).unwrap();
        assert!(x.contains("bad") && !x.contains("secret"));
    }

    /// Installs a zip with these files and lists what is there.
    fn other(tag: &str, zip: &str, files: &[(&str, &str)]) -> (Tmp, Game, Vec<Mod>) {
        let (t, g) = game(tag);
        g.install(&g.plan(&zip_of(&t, zip, files)).unwrap(), &t.0.join("b")).unwrap();
        let l = g.list();
        (t, g, l)
    }

    #[test]
    fn zips_of_other_people_are_understood() {
        let lua = ("Scripts/main.lua", "print(1)");
        for (tag, zip, files) in [
            ("bare", "Torch v1.2.zip", vec![lua, ("README.txt", "hi")]),
            ("folder", "x.zip", vec![("Torch/Scripts/main.lua", ""), ("README.md", "hi"), ("Torch/notes/a.txt", "")]),
            ("mods", "x.zip", vec![("Mods/Torch/scripts/main.lua", ""), ("Mods/Torch/readme.md", "hi")]),
            ("win64", "x.zip", vec![("Torch 1.0/Binaries/Win64/ue4ss/Mods/Torch/Scripts/main.lua", ""), ("Torch 1.0/readme.md", "hi")]),
            ("cpp", "x.zip", vec![("Torch/dlls/main.dll", ""), ("Torch/README.md", "hi")]),
            ("txt", "x.zip", vec![("ue4ss/Mods/mods.txt", "Torch : 1\n"), ("ue4ss/Mods/Torch/Scripts/main.lua", ""), ("readme.txt", "hi")]),
        ] {
            let (_t, _g, l) = other(tag, zip, &files);
            assert_eq!(l.len(), 1, "{tag}");
            assert!(l[0].id == "Torch" && l[0].enabled && l[0].readme.is_some(), "{tag}: {:?}", l[0]);
        }
        let (_t, g, l) = other("pak", "x.zip", &[("Nice/Nice_P.pak", ""), ("Nice/Nice_P.utoc", ""), ("Nice/picture.jpg", ""), ("LogicMods/L.pak", "")]);
        assert_eq!(l.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(), ["L", "Nice_P"]);
        assert!(g.path(LOGIC).join("L.pak").is_file());
        let (t, g) = game("choose");
        assert!(g.plan(&zip_of(&t, "c.zip", &[("Red/a.pak", "1"), ("Blue/a.pak", "2")])).is_err());
    }

    #[test]
    fn versions_and_descriptions_are_read_from_the_code() {
        for (l, v) in [("local VERSION = \"0.2.3\"", Some("0.2.3")), ("local NAME, VERSION = \"Torch\", \"2.1.0\" -- a, b", Some("2.1.0")), ("VERSION='1'", Some("1")),
            ("local VERSION = make()", None), ("local M = { VERSION = VERSION }", None), ("log(VERSION)", None)] {
            assert_eq!(lua_version(l).as_deref(), v, "{l}");
        }
        assert_eq!(lua_about("-- Torch: lights the way.\nx", "Torch").as_deref(), Some("lights the way."));
        assert_eq!(lua_about("-- Copyright: me", "Torch"), None);
    }

    #[test]
    fn half_a_loader_is_left_out() {
        let (t, g) = game("half");
        let p = g.plan(&zip_of(&t, "h.zip", &[("dwmapi.dll", "old"), ("Mods/A/Scripts/main.lua", "")])).unwrap();
        assert_eq!((p.left_out, p.mods.len()), (1, 1));
        assert!(!p.files.iter().any(|f| f.1.ends_with(LOADER)));
    }

    #[test]
    fn mod_json_tells_author_version_and_what_to_keep() {
        let json = |v: &str| format!("\u{feff}{{\"name\":\"The Torch\",\"version\":\"{v}\",\"author\":\"Somebody\",\"readme\":\"docs/help.txt\",\"settings\":\"..\\\\x\",\"keep\":[\"config.lua\"],\"later\":1}}");
        let files = |v: &str| [("Torch/Scripts/main.lua".to_owned(), v.to_owned()), ("Torch/mod.json".into(), json(v)), ("Torch/docs/help.txt".into(), "h".into()), ("Torch/config.lua".into(), v.into())];
        let (t, g) = game("json");
        let b = t.0.join("b");
        for v in ["1.0", "1.1"] {
            let f = files(v);
            let p = g.plan(&zip_of(&t, "t.zip", &f.iter().map(|x| (x.0.as_str(), x.1.as_str())).collect::<Vec<_>>())).unwrap();
            assert_eq!(p.mods, [("Torch".to_owned(), (v == "1.1").then(|| "1.0".to_owned()), v.to_owned())]);
            g.install(&p, &b).unwrap();
        }
        let m = &g.list()[0];
        assert_eq!((m.name.as_str(), m.author.as_str(), m.version.as_str()), ("The Torch", "Somebody", "1.1"));
        assert!(m.readme.as_ref().unwrap().ends_with("docs/help.txt") && m.settings.is_none());
        assert_eq!(read(&g, &format!("{MODS}/Torch/config.lua")), "1.0");
    }

    /// With a copy of a real game folder: ITR2MM_GAME=<folder> ITR2MM_ZIP=<package>, and
    /// ITR2MM_KEEP=1 to leave the package installed.
    #[test]
    fn a_real_package_installs_and_undoes() {
        let (Ok(game), Ok(zip)) = (std::env::var("ITR2MM_GAME"), std::env::var("ITR2MM_ZIP")) else { return };
        let g = Game::open(Path::new(&game)).unwrap();
        let b = g.dir.join("../backups-test");
        g.install(&g.plan(Path::new(&zip)).unwrap(), &b).unwrap();
        for m in g.list() {
            println!("{} {} {}", m.name, m.version, m.enabled);
        }
        let again = g.plan(Path::new(&zip)).unwrap();
        assert_eq!(again.count(&Action::Add) + again.count(&Action::Replace), 0);
        if std::env::var_os("ITR2MM_KEEP").is_none() {
            g.undo(&b).unwrap();
        }
    }
}
