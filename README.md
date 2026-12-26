# Gulpy

<img src="官网/assets/anim/h-idle.webp" width="380" align="right" alt="一只薄荷绿色的果冻史莱姆站在桌面上，眨着眼看向前方">

**一只住在 Mac 桌面上、会吃文件的果冻史莱姆。**

把文件拖到 Gulpy 嘴边，它「啊呜」一口吃下去，再按你定的规矩办：进废纸篓、送到文件夹、认出图片里的字，或者打包。

[![License](https://img.shields.io/badge/license-MIT-0e7a5f)](LICENSE)
[![Release](https://img.shields.io/github/v/release/Huang-Yangkai/gulpy?color=0e7a5f)](https://github.com/Huang-Yangkai/gulpy/releases/latest)
![macOS](https://img.shields.io/badge/macOS-14%2B-17242b)

**[下载 Gulpy](https://gulpy-crbc.zai.site/)** · macOS 14 或更新 · Apple 芯片和 Intel 通用 · 安装包 3.8 MB · 不联网

官网 <https://gulpy-crbc.zai.site/> 上每一项都有会动的演示。这个页面里的动图也都是从 Gulpy 本身录下来的，不是示意画。

<br clear="right">

## 它能做什么

### 吃文件

一次最多吃 3 个。吃下去之后怎么办，在设置的「吃文件」里选一个：

| | |
|:--|:--|
| <img src="官网/assets/anim/j-trash.webp" width="250" alt="史莱姆吃下文件，打了个嗝，文件进了废纸篓"> | **删除**<br>消化完就进废纸篓。没消化完的由它保管，吐出来会放回原处，关掉应用也不会丢。<br>它说：「嗝～「周报.txt」消化完了，在废纸篓里」 |
| <img src="官网/assets/anim/j-send.webp" width="250" alt="史莱姆把吃下的文件送进了文件夹"> | **送到文件夹**<br>先选好一个文件夹。把文件拖到它嘴边，马上就送到，一次多少个都行。打开「复制一份送过去」，原来的文件就留在原处。<br>它说：「嗖！3 个都送到「归档」啦～」 |
| <img src="官网/assets/anim/j-read.webp" width="250" alt="史莱姆认出了截图里的字"> | **认字**<br>喂它截图或照片，它认出里面的字并帮你复制好，粘贴就能用。图片不动，也不会上传。<br>它说：「认出 128 个字，已经帮你复制好啦～」 |
| <img src="官网/assets/anim/j-pack.webp" width="250" alt="史莱姆把几个文件打包成了压缩包"> | **打包**<br>喂它几个文件，它就在旁边放一个压缩包；喂它压缩包，就帮你解开。原来的文件不动。<br>它说：「呸！打包成「归档.zip」，放在原来的地方啦～」 |
| <img src="官网/assets/anim/j-hold.webp" width="250" alt="史莱姆把文件先收在肚子里"> | **先拿着**<br>把文件交给它拿着，到了要用的地方，从它肚子里拖出来就行。最多拿 3 份，拖出来之前文件一直留在原处。<br>它说：「拿好啦，要用时从我肚子里拖出来～」 |

### 来了新下载就问我

在设置里打开「来了新下载就问我」，它就替你盯着「下载」文件夹。每下好一批，就叼着探头问一句：留着、归档，还是删除。你不点，文件就原样留着。这个开关默认是关着的。

### 它感觉得到这台 Mac

打开「感觉得到电脑」，它的样子会跟着 Mac 的状态变：快没电会蔫，电脑一直很忙会冒汗，磁盘快满会撑得圆滚滚。

### 跟着你的作息，也需要你照顾

它不是一张会动的贴纸：会饿、会困、要人陪。关掉「需要照顾」，它就只是安安静静陪着你。

- **摸一摸，它会开心**：用指针在它身上滑一滑，它会眯起眼睛冒爱心；戳太多次会生气。
- **拎起来、晃一晃**：按住它拖动就把它拎起来，晃得太狠会晕。松手以后是落回地面还是站在原地，看设置里的「固定地面」。
- **深夜没人理就打盹**：打开「跟着作息」，傍晚它会打哈欠、少走动；深夜打盹时，碰一下就醒。
- **圣诞节戴上小红帽**：打开「过节打扮」，圣诞节前后它会自己戴上小红帽。
- **照顾它**：设置里的「养成」有喂食、玩耍、哄睡、护理四个按钮。

### 外观

- 六种预设颜色（原色薄荷绿、天蓝、葡萄、蜜桃、草莓、柠檬），也可以自己挑；小、中、大、特大四档大小，还可以用滑杆细调，或者直接在它身上双指捏合。
- 不透明度从 20% 到完全不透明。
- 玻璃质感：打开之后，它像放大镜一样折射身后的画面。需要 Mac 的显卡支持。
- 再来一只：桌面上可以同时住好几只，它们会互相串门、互相碰撞。

## 不联网，也知道分寸

它是一个只住在你这台 Mac 上的小东西。文件、截图和它认出来的字，都不离开这台电脑。

- **不联网**：应用里没有任何联网代码。认字是在本机完成的，图片不需要也不会上传。
- **删除就是进废纸篓**：被它「删除」的文件消化完才进废纸篓。没消化完的由它保管，随时能吐回原处，关掉应用也不会丢。
- **重要的东西它不吃**：个人文件夹、整个磁盘、系统的一部分和 Gulpy 自己，拖过去它会说：「这个太重要了，我不敢吃！」
- **权限用到才要**：只有打开「来了新下载就问我」，才需要访问「下载」文件夹。玻璃质感一般不用任何权限；系统不支持直接折射时才需要「屏幕录制」，画面只用来画宠物，不会保存或上传。

## 安装

1. 从[官网](https://gulpy-crbc.zai.site/)或 [Releases](https://github.com/Huang-Yangkai/gulpy/releases/latest) 下载 `Gulpy-<版本>.dmg`，把 Gulpy 拖到旁边的「应用程序」文件夹里。
2. 在「应用程序」里双击 Gulpy。看到提示后点「完成」，不要点「移到废纸篓」。
3. 打开系统设置 → 隐私与安全性，往下翻，在提到 Gulpy 的那一行点「仍要打开」，再确认一次。

它没有经过苹果公证，所以第一次要多点这两步，之后就可以直接双击打开。

桌面上就多了一只史莱姆。它没有 Dock 图标：要改设置或者退出，右键点它，或者点菜单栏里的小图标。

每个 Release 的说明里都有 DMG 的 SHA-256，可以用 `shasum -a 256 Gulpy-<版本>.dmg` 核对。

## 从源码构建

需要 macOS 14 或更新，以及带 Swift 5.9 的 Xcode 或命令行工具。

```sh
git clone https://github.com/Huang-Yangkai/gulpy.git
cd gulpy
swift test                # 跑一遍测试
scripts/build-app.sh      # 生成 dist/Gulpy.app
open dist/Gulpy.app
scripts/make-dmg.sh       # 生成 dist/Gulpy-<版本>.dmg，Apple 芯片和 Intel 通用
```

这样打出来的包和正式发布的是同一个应用（标识都是 `dev.desktoppet.app`），所以设置、肚子里的文件都是共用的。Gulpy 正在运行的时候构建脚本会拒绝覆盖它：先退出，再构建。

从源码打的包只有临时签名，没有 Developer ID 签名和公证，第一次打开的办法和上面一样。

### 开发时用的几个参数

直接运行 `dist/Gulpy.app/Contents/MacOS/Gulpy` 时可以带这些参数，只供开发时录演示、做调试用，解析它们的代码在 `AppDelegate.swift` 里：

- `--record <目录> [秒数]`：把宠物窗口每秒 30 帧存成 PNG，另有一个 `frames.txt` 记下时间和窗口位置。官网的动图就是这样录的。
- `--demo <动作>`、`--say <文字>`、`--at x y`：让它当场演示某个动作、说一句话、出现在指定位置。
- `--settings [页面]`：启动后直接打开设置。

## 代码结构

```
Sources/DesktopPet/
  main.swift, AppDelegate.swift        菜单栏程序的入口，设置和退出都从这里出
  PetEngine/                           史莱姆本体：窗口、精灵、软体，走动、被拎起来（源自 OceanPet）
  Glass/                               玻璃质感：把身后的画面折进身体里
  Stomach.swift                        吃下去、还在消化的文件
  Pocket.swift                         先拿着的文件
  Keepsakes.swift                      喂给它的文字和链接，之后可以再复制
  FileTools.swift                      对文件做的事：认字、打包、解包、送走
  SlimeRoster.swift, Company.swift     桌面上的几只史莱姆，以及它们互相串门
  MacSense.swift, DayRhythm.swift      感觉这台 Mac：电量、忙不忙、磁盘；作息
  Habit.swift, HabitEngine.swift       养成：饿、困、要人陪
  PetSpeech.swift, MessageBubble.swift 它说的话和头顶的气泡
  SettingsView.swift, SettingsViewModel.swift, PetPreferences.swift   设置窗口和各项设置
  FrameRecorder.swift                  开发用的逐帧录制
Tests/DesktopPetTests/                 测试
Support/                               Info.plist 和应用图标
scripts/                               build-app.sh、make-dmg.sh、update-site.sh，以及画出美术、合成音效的脚本
docs/                                  设计笔记
官网/                                  下载页的源码：一个 index.html 和 assets/
```

仓库目录叫 `desktop-pet-phase3`、Swift 包叫 `DesktopPet`，是这个项目最初的名字；应用对外叫 **Gulpy**。

### 美术和音效

默认形象「果冻」、应用图标和菜单栏图标由 `scripts/art/make_jelly.py` 画出来（需要 python3、numpy、Pillow、rsvg-convert 和 macOS 的 iconutil）；音效由 `scripts/art/make_sounds.py` 合成（只需要 python3），没有录制任何声音。

### 下载页

`官网/index.html` 是一个单文件的静态页面（样式和脚本都写在里面），用任何静态服务器都能托管，直接双击打开也行。页面上的动图在 `官网/assets/anim/`。

发布新版本时：

```bash
scripts/make-dmg.sh       # 先生成安装包
scripts/update-site.sh    # 改好页面里的版本号、大小和 SHA-256，并把安装包放到 index.html 旁边
```

然后部署整个 `官网/` 文件夹。线上的 `assets/` 会被浏览器缓存一年，所以换图时要换一个文件名，否则来过的人看到的还是旧图。

## 致谢

史莱姆的身体——窗口、精灵、走动和被拎起来的那部分——源自 [OceanPet](https://github.com/cpp285/OceanPet)（MIT 许可），在这个基础上改成了软体，加了说话、作息、吃文件和玻璃质感。没有使用 OceanPet 的任何美术或音效。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 许可

[MIT](LICENSE) © 2026 Huang-Yangkai

---

## English

**Gulpy** is a jelly slime that lives on your Mac's desktop and eats files. Drop files on it and it gulps them down, then does what you told it to: move them to the Trash, send them to a folder, read the text in screenshots and copy it to the clipboard, or zip them. It holds up to three files at a time; nothing is uploaded anywhere — the app contains no networking code at all.

It also notices the Mac it lives on (it droops on low battery, sweats when the computer is busy, rounds out when the disk is nearly full), keeps hours, likes being stroked, gets dizzy when shaken, and can be recoloured, resized and turned into real glass. Several can live on the desktop at once.

- **Download:** <https://gulpy-crbc.zai.site/> (the website is in Chinese) · macOS 14 or later · Universal (Apple silicon and Intel) · 3.8 MB · not notarized, so open it from System Settings → Privacy & Security the first time.
- **Build:** `swift test`, then `scripts/build-app.sh` to get `dist/Gulpy.app` and `scripts/make-dmg.sh` for a DMG. You need Swift 5.9 on macOS 14 or later.
- **License:** MIT. The pet engine is derived from [OceanPet](https://github.com/cpp285/OceanPet) (MIT); see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
