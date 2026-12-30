<p align="center">
  <img src="assets/readme/cover.jpg" width="100%" alt="NVControl — NVDriver controls for macOS">
</p>

<p align="center">
  <a href="https://github.com/xnpty/NVControl-NVDriver/releases/download/v1.0/NVControl-NVDriver-v1.0.dmg"><strong>↓ Download for macOS</strong></a>
  &nbsp; · &nbsp;
  <a href="https://github.com/xnpty/NVControl-NVDriver/releases/tag/v1.0">Release notes</a>
  &nbsp; · &nbsp;
  <a href="https://github.com/lzhoang2801/NVDriver">NVDriver upstream</a>
  &nbsp; · &nbsp;
  <a href="#build-and-verify">Build from source</a>
</p>

<p align="center">
  <strong>macOS 13+</strong> &nbsp; · &nbsp; Intel x86_64 &nbsp; · &nbsp; English &amp; Tiếng Việt
</p>

**NVControl** is a native macOS control panel for [NVDriver](https://github.com/lzhoang2801/NVDriver). Track GPU load, temperature, power and VRAM from the menu bar. Give each app its own GPU settings, or launch a game with a specific Java runtime and graphics backend.

<p align="center">
  <a href="assets/readme/review.jpg"><img src="assets/readme/review.jpg" width="49%" alt="Review a Metal setting and its proposed value before applying the change"></a>
  <a href="assets/readme/profiles.jpg"><img src="assets/readme/profiles.jpg" width="49%" alt="Separate launch profiles and Terminal commands for Safari and QuickTime Player"></a>
  <br>
  <a href="assets/readme/display.jpg"><img src="assets/readme/display.jpg" width="49%" alt="Display resolution, refresh rate, gamma, contrast and color warmth controls"></a>
  <a href="assets/readme/templates.jpg"><img src="assets/readme/templates.jpg" width="49%" alt="Create an app profile from a template for WebKit, OpenGL or compute workloads"></a>
</p>

## Get started

1. **Install the app.** Open the [v1.0 disk image](https://github.com/xnpty/NVControl-NVDriver/releases/download/v1.0/NVControl-NVDriver-v1.0.dmg) and drag **NVControl** to **Applications**. The image contains NVControl 1.4.1 (build 8), signed ad hoc and not notarized by Apple. Install [NVDriver](https://github.com/lzhoang2801/NVDriver) separately.
2. **Check your GPU.** Open **Overview** to see live activity. Press **⌘R** after connecting or removing a GPU. NVControl reads the current configuration on first launch without applying a profile.
3. **Choose what to change.** Use **Performance** for Metal and boot settings, **Display & Color** for the selected screen, or **App Profiles** for a single app. Review pending driver changes before you apply them.

<p align="center">
  <a href="#app-profiles">App profiles</a> &nbsp; · &nbsp;
  <a href="#java-minecraft-and-launchers">Java &amp; Minecraft</a> &nbsp; · &nbsp;
  <a href="#nvk-and-zink-availability">NVK &amp; Zink</a> &nbsp; · &nbsp;
  <a href="#how-nvcontrol-reads-this-mac">Driver checks</a>
</p>

## App profiles

Add a macOS app or a JAR in **App Profiles**. Choose a backend, save the profile, quit the target app and click **Launch**. **Copy CLI** gives you a Terminal command built from the same launch plan.

| Workload | Graphics backend | What NVControl configures |
| --- | --- | --- |
| Everyday apps and standard Java | **macOS Default (Metal)** | Keeps the system defaults unless you select a Metal GPU or add overrides. |
| OpenGL games, including standard Minecraft Java Edition | **OpenGL Zink (→ NVK)** | Loads the Zink and CGL libraries to render OpenGL through Vulkan. |
| Java games or mods that use Vulkan | **Java / LWJGL Vulkan (NVK)** | Points LWJGL at the detected Vulkan library unless you supply your own flag. |
| Native Vulkan apps | **Native Vulkan (Mesa NVK)** | Selects the verified NVK driver for the new process. |

### Launch an app with a Metal GPU

Choose **Pin Exact GPU** in the profile. You can change the GPU on the saved card. The monitoring selector and the GPU used to launch an app are independent. Leave the GPU selection at **macOS default** to pass no filter.

<details>
<summary><strong>How GPU selection works and when to refresh it</strong></summary>

NVControl saves the device model and service location, then resolves its current registry ID on each launch. It tests the undocumented process-local `ALLOWED_GPU_IDS` filter in fresh processes with a negative control and the selected GPU. Each pinned device must pass its own test. Every selected device must support each requested Metal override. GPU-only profiles work without NVMTL settings.

A missing, ambiguous or unverified selection blocks launch until you choose again. Copy the Terminal command again after a reboot or GPU change because registry IDs can change. WindowServer settings are under **Performance**.

The filter affects Metal in the new process. Helpers and other graphics APIs can ignore it. Check the renderer in the app itself, especially for Vulkan. Pinning a GPU leaves the display path and global settings unchanged. A muxless laptop needs working Metal drivers for both GPUs and compatible display sharing.

</details>

## Java, Minecraft and launchers

1. **Select Java.** Choose the JDK your game or modpack requires. NVControl lists detected runtimes with versions from their local metadata. You can also browse to a Java executable, Java home or JDK bundle, including runtimes managed by Prism, Adoptium or Azul.
2. **Add JVM arguments.** Enter options such as `-XX:+UseG1GC -Dname="My Game"`. Quote spaces, use `--key=value` for long options and leave out `-jar` and the target path. NVControl passes arguments without evaluating shell expressions.
3. **Choose the game’s backend.** A JAR alone does not select Vulkan. Use **OpenGL Zink** for an OpenGL game or **Java / LWJGL Vulkan** for a Vulkan renderer. You can override `-Dorg.lwjgl.vulkan.libname` in the profile.
4. **Launch or copy the settings.** In Prism, MultiMC or Modrinth, paste **Copy JVM flags** into the instance’s Java arguments field. **Copy Env** provides separate `KEY=value` rows. Set heap options such as `-Xmx` in one place only. **For Launchers** lists wrapper commands when available.

<details>
<summary><strong>Java discovery and child JVMs</strong></summary>

For direct JAR launches, an explicit Java selection takes priority. If it disappears, NVControl reports an error. Automatic discovery checks `JAVA_HOME`, `/usr/libexec/java_home`, user and system JDK bundles, then Homebrew. The system Java stub is a last resort for launches without dynamic linker overrides. Zink requires a real Java executable. NVControl starts it in the JAR’s directory.

Direct JAR launches normally put JVM flags before `-jar`. When the profile supplies flags, NVControl clears inherited `_JAVA_OPTIONS`, `JAVA_TOOL_OPTIONS` and `JDK_JAVA_OPTIONS` in the child before applying them.

For a launcher JAR that starts another JVM, enable **Pass flags through the environment for child JVMs**. An `.app` already uses the environment. Choose `_JAVA_OPTIONS` or try `JAVA_TOOL_OPTIONS` if the launcher clears the first variable. An explicit JDK sets `JAVA_HOME`. These changes apply only to the launch.

Launchers can select a different Java runtime, and protected processes may drop `DYLD_*`. In either case, configure the game instance directly. NVControl asks `NSWorkspace` for a new app instance. Its Terminal preview uses `open -n --env`. Some apps restrict multiple instances or ignore overrides.

</details>

<details>
<summary><strong>Check the Minecraft renderer or troubleshoot a JavaFX launcher</strong></summary>

Look in the game’s `logs/latest.log` for **OpenGL Renderer**. A line containing both `zink` and `MESA_NVK` identifies Zink running on NVK. The launcher can use a different renderer.

If the JavaFX interface of a launcher such as TLauncher crashes during graphics initialization, try `-Dprism.order=sw` through `JAVA_TOOL_OPTIONS`. This selects software rendering for JavaFX.

If the game crashes while presenting frames, leave **Zink async swap** off and try disabling **Zink GLThread** and **Zink No-Error**. NVControl keeps swaps off GLThread by default when the runtime supports `NVKZINK_ASYNC_SWAP`. Available controls depend on the installed runtime.

</details>

## NVK and Zink availability

The optional graphics backends use the [NVK runtime from the xnpty/NVDriver fork](https://github.com/xnpty/NVDriver/tree/master/src/userspace/nvk). They require an accelerator with `NVSharedUserClient` ABI v2 or newer. The [runtime build script](https://github.com/xnpty/NVDriver/blob/master/tools/build_nvk_stack.sh) is maintained in that fork.

Use **Select NVK folder** for a separate installation in a single profile. Otherwise, NVControl checks `NVK_RUNTIME_DIR` and defaults to `/Library/NVDriver/nvk`. The app rechecks an explicit selection before launch. If a saved backend becomes unavailable, restore the runtime or switch the profile to the system default.

<details>
<summary><strong>Runtime files, environment variables and memory limits</strong></summary>

NVControl verifies that the Vulkan ICD, window system integration library (WSI) and native renderer belong to the same installation. Zink also requires its native library, CGL, the interposer and a `libvulkan.1.dylib` link to the WSI. A missing component disables the affected backend.

Both `VK_DRIVER_FILES` and `VK_ICD_FILENAMES` point to the verified ICD. Only Zink adds the library path and interposer. The driver manages memory budgets and BAR apertures. The optional descriptor buffer setting requires matching runtime symbols and a full BAR aperture on all detected NVK accelerators.

</details>

## How NVControl reads this Mac

<details>
<summary><strong>Hardware detection and telemetry</strong></summary>

NVControl reads the selected NVAccelerator and its PCI parent. The menu agent samples live counters without creating a Metal rendering context. The main window reads the session, startup arguments and installed driver components asynchronously.

NVControl matches the selected accelerator to its Metal device. It compares the UUIDs of the loaded NVMTLDriver and shader compiler with the files on disk before scanning for known keys. Kernel options require a matching UUID for the installed and loaded NVRMOpen or NVGeForce extension. NVControl also checks Tensor Core, ZCULL and compression support. Telemetry can remain available when settings cannot be verified.

The GPU name is a display label. NVControl derives the architecture from `NVArch`, `NVSMVersion` and `NVChipset`. Missing or conflicting fields leave the family unknown. Explicit VRAM capacity takes priority over the sum of used and free bytes from one sample. If either counter is missing, that sum is unavailable. The Metal working-set recommendation is a separate metric.

</details>

<details>
<summary><strong>Metal settings, boot arguments and backups</strong></summary>

- **Metal** shows per-user launchd overrides for newly launched apps. **Unset** means no session override was found. Unknown values remain distinct from explicit on and off settings. On drivers that use the old TF32 variable as a fallback for FP16 tolerance, only one editor appears.
- **Boot** separates arguments in use from those saved in NVRAM. Edits target the next startup. A bootloader can supply its own values, so compare them again after reboot.
- **Apply** previews changed keys, checks for external edits and requires a successful backup before writing. NVRAM changes require administrator approval. NVControl reads the settings back after writing, including after a partial failure. Optional persistence uses its own login agent and respects recognized assignments from other agents.
- **Presets, imports and backups** affect supported settings only. A JSON import merges compatible values and leaves the current display and unrelated settings intact. Restoring a backup preserves unrelated boot arguments.

</details>

## Interface

<details>
<summary><strong>Menu bar, display controls and window behavior</strong></summary>

**GPU Details** expands in the menu panel. **NVDriver Settings** opens Performance. **Icon Only** pauses menu polling while the panel is closed. **On Demand** pauses window sampling while hidden. Charts retain up to 60 samples.

**Display & Color** uses the selected display’s initial color table as a reference and reads back each adjustment. **Restore colors** returns to that reference. The separate **macOS Smoothness** setting in System saves the five existing animation preferences and restores them when turned off. Changes may require signing in again.

NVControl uses Liquid Glass where available and a material fallback on earlier systems. It respects Reduce Motion and Reduce Transparency. Swipe horizontally in Performance to move between sections.

The window releases inactive views after about 18 seconds without switching tabs or when hidden. The selected section and pending settings stay in the window model. Closing the main window discards uncommitted edits.

</details>

## Build and verify

Use a Swift 6 toolchain and a macOS SDK that provides the UI APIs. The minimum deployment target is macOS 13.

```bash
swift test
swift test -c release
bash scripts/build_app.sh
open dist/NVControl.app
```

Run `bash scripts/build_dmg.sh` after building to package the app for the build architecture. The tests simulate configuration writes in memory and leave host settings untouched.

<details>
<summary><strong>Run hardware and GPU selection diagnostics</strong></summary>

```bash
dist/NVControl.app/Contents/MacOS/NVControl --probe
dist/NVControl.app/Contents/MacOS/NVControl --probe-launch-gpus
```

The first command checks hardware, telemetry and video decoding. VideoToolbox support, active sessions and GPU-specific capabilities are reported separately. The second command tests Metal device selection on the current macOS build.

</details>

---

<p align="center">
  <a href="https://github.com/lzhoang2801/NVDriver">NVDriver</a>
  &nbsp; · &nbsp;
  <a href="https://github.com/xnpty/NVControl-NVDriver/releases">Releases</a>
  &nbsp; · &nbsp;
  <a href="LICENSE">MIT License</a>
</p>
