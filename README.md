# OTAKU To-do

A native, offline macOS desktop to-do companion. Requires an Apple Silicon Mac with macOS 27 or later.

## Use

Open **OTAKU.app**. Hover over the OTAKU app icon head to open the task card. Drag the head or the card header to move it. Your categories (Work, PR and Alert to start with) are shown together.

- Click **+** on the right of a category to open a new task row. Type and press Return to save it; leaving the field also saves non-empty text. No permanent placeholder rows are shown.
- Click a task to edit; changes save while you type. Press Escape to finish editing.
- Click its circle to complete or restore it. Completed tasks stay at the bottom of their own category, grey with a strikethrough.
- Hover over a task and click **×** to delete it.
- **Categories:** click a category name to rename it (Return or Escape finishes; clearing the name puts the old one back). Hover over a category and click the **×** right after its name to delete it. OTAKU asks first, and the category's tasks are deleted with it. To add a category, hover just below the last category until **+** appears, click, type a name in the **New** field and press Return.
- Clearing all of a task's text and finishing editing (Return, Escape or leaving the field) deletes the task. While you are still typing, an empty row stays put.
- Moving the pointer away collapses the card after a short delay; an active text field keeps it open. Press Escape to finish editing before moving away. Clicking outside OTAKU also finishes editing and saves.
- Typing in the card doesn't take focus away from the app you were using.
- Use the menu bar checkmark for **Show To-do**, **Change Character…**, **Launch at Login**, **Login Item Settings…**, or **Quit**.

### Change Character

Open the card and click the small masks button next to **OTAKU**. You can also right-click the head or the card header, or use the menu bar checkmark, and choose **Change Character…** (⌘, while OTAKU is active). The right-click menu has the same items as the menu bar checkmark, which helps if the checkmark is hidden behind the notch.

- The window shows every picture in the `public` folder (`public_dir` in `conf.yaml`), re-read each time it opens. **Choose Image…** picks a PNG, JPEG, HEIC, TIFF, GIF or WebP from anywhere.
- Selecting a picture shows a large preview and the exact 74 × 74 head. **Use This Character** applies it immediately. **Reset to Default** goes back to `hachiware.png`.
- Pictures are shaped automatically. Transparent images are trimmed to the visible character. Images without transparency (like `images.jpeg`) have their background and any thin frame removed, while white inside the character's outline is kept. The result is fitted into a square without stretching and saved at 222 × 222 px (3× for Retina).
- The shaped copy is saved in `data/characters/`, so the original can be moved or deleted. If it goes missing, the head falls back to `public/hachiware.png`, then to the copy bundled in the app. Files over 30 MB, or files that aren't images, are refused with a message.

The app requests launch at login on first run. If macOS requires approval, allow it under **System Settings → General → Login Items**. OTAKU runs in place from `build/OTAKU.app` in this folder. Nothing is copied to Applications, so no administrator rights are needed. Keep the folder where it is: login launch points at that path. If a rebuild ever leaves OTAKU switched off in Login Items, turn **Launch at Login** on again from the menu. It does not request Accessibility or screen recording permission.

Tasks are saved atomically in the background to `data/tasks.json` in this folder (see **Configuration**). Rapid changes are combined into one write, and quitting flushes pending changes. Window position is remembered. This is a local personal app, without cloud sync, deadlines or notifications. Back up the JSON file if needed. Deleting a task is permanent. Files from the first version (fixed Work/PR/Alert) are upgraded automatically on launch, and the old file is kept as `tasks.v1-backup.json`. If the file is ever unreadable, it's kept as `tasks.corrupt-<timestamp>.json` and OTAKU starts with an empty list.

## Configuration

`conf.yaml` in this folder sets where OTAKU keeps its files:

```yaml
data_dir: data       # tasks.json and characters/
public_dir: public   # pictures for Change Character; hachiware.png is the default
```

- Relative paths are relative to `conf.yaml`'s folder, so you can move or copy the whole folder anywhere, including to another Mac. `~`, `$HOME` and absolute paths also work, for example `data_dir: ~/Dropbox/otaku-data`.
- OTAKU finds `conf.yaml` by looking in the app's folder and up to three folders above it. `build/OTAKU.app` uses the one in this folder. Set `OTAKU_CONFIG=/path/to/file.yaml` to use another file.
- Restart OTAKU after editing it (`./start.sh --restart`). `./start.sh --paths` shows which file and folders are in use.
- If the file has a mistake, OTAKU shows an alert at launch, naming the line, and uses `data` and `public` next to it.
- Without a `conf.yaml`, OTAKU uses `data` and `public` in the project folder, or `~/Library/Application Support/OTAKU` if it can't find one.
- Only simple `key: value` lines are supported (no nesting or lists). Moving `data_dir` doesn't move existing files: copy `tasks.json` and `characters/` to the new folder yourself.

The chosen character and the head's position are stored in macOS preferences, not in the folder. On another Mac, pick the character again with Change Character.

## Build and verify

Run `build.sh` with Apple's Command Line Tools installed. The script compiles an app bundle, applies a local ad-hoc signature, and runs persistence, task-operation and character-shaping checks. No third-party dependencies or downloads. The app is written in Swift with AppKit, using only Apple frameworks.

```
./install.sh                # build + test, then (re)start OTAKU from build/OTAKU.app
./start.sh                  # start OTAKU by absolute path   (--restart, --stop, --status)

./build.sh                  # test, build, bundle, sign → build/OTAKU.app
./build.sh --ui-test        # …and drive the real widget through the editing flow (shows it briefly)
./build.sh --snapshot DIR   # …and render the UI offscreen to PNGs in DIR (sample data)
```

Tests use a temporary data folder (`OTAKU_DATA_DIR`) and never touch your tasks. Builds happen in `build/work`; the live `build/OTAKU.app` is replaced only after every check passes, and if OTAKU is running it is quit gracefully (pending changes are saved, as with Quit) and restarted. A failed build leaves the running app untouched. `--no-build` just restarts it, and `--no-start` only builds. Your data folder is never touched. `start.sh` passes any `OTAKU_*` environment variables through to the app, e.g. `OTAKU_DATA_DIR=/tmp/scratch ./start.sh` runs a test copy on a scratch folder.

Project layout: `Sources/Core` (task model, store, character shaping; Foundation/CoreGraphics/ImageIO only, shared with tests), `Sources/App` (AppKit UI), `Tests/main.swift`, `Tools/icontool` (makes the app icon from `hachiware.png`), `Resources/Info.plist`.

The collapsed widget is 74 × 74 points (half the original width and height). The expanded card is 300 points wide; its height fits the task content with two extra lines of breathing room. It only scrolls at the screen-height limit, without a visible scrollbar. Category headings are 17-point Baskerville; task text is 14-point Baskerville. Completed tasks use rendered text so the grey strikethrough is reliable, with click-to-edit text fields shown only when needed. It uses artwork from the `public` folder, with hachiware.png displayed through a head-sized viewport.
