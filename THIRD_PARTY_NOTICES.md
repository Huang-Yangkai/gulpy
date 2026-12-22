# Third-party notices

## OceanPet

These parts of the project are derived from
[OceanPet](https://github.com/cpp285/OceanPet) at commit
`f6424669d1b887bb513e9e26ed9996fb855d764c`:

- `Sources/DesktopPet/PetEngine/`
- `Tests/DesktopPetTests/PetEngine/`
- `scripts/build-app.sh` (app layout) and `Support/Info.plist`

Local changes to the upstream code:

- Storage keys and folders were renamed to `desktoppet.*` / `DesktopPet`.
- `CharacterStore` finds the resource bundle through `Bundle.module` only; the extra packaged-app
  path upstream checked does not exist in SwiftPM's bundle layout.
- Chat-only parts were left out (DeepSeek chat, voice input, wake word, local notes) and the
  chat-related manifest fields were removed from `PetCharacter.swift`.
- Visual states `hungry` and `bored` were added, together with a resting state, short reactions
  and hide/show on `PetWindowController`.
- `PetScene.isOpaque` now reads the sprite sheet the right way up. Upstream sampled from the
  other row of the sheet, vertically flipped, so clicks were matched against the wrong cells.
- Idle breathing and the step hop were made more visible for smooth (non-pixel) artwork.
- A size control was added: `PetWindowController.setScale` resizes the window and the scene
  together, where upstream hard-coded one size.
- Settings that upstream hard-coded (roaming range, how often the pet acts, the click sound,
  the window level) now come from `PetPreferences`.
- The pet is a soft body (`JellyField`): a grid of springs drawn over body and face as a warp.
  It lags, bulges and swings back when the window is accelerated, so it wobbles when the mouse
  shakes it while it is carried (`PetScene.startCarry` / `endCarry`), and every touch, landing
  and fidget is a jolt into that same body rather than an animation of its own. The face layer
  turns a little towards the cursor and glances around by itself; care actions raise small
  symbols (`PetScene.emit`).
- The ground shadow is drawn by the app as a separate node instead of being part of the artwork,
  so that it can stay behind while the pet hops or is carried.
- Frames of a pack may leave a margin around the pet (`body` in the manifest) that the soft body
  can move into; the app fits that box into the window.
- Click feedback (the wobble and the sound) is given the moment the pointer goes down. Upstream
  waited for mouse-up plus the double-click interval, which felt like a lag of half a second.
- Frame rate follows what the pet is doing: 60 fps only for walking, bouncing and dragging,
  30 fps otherwise, and nothing at all while hidden.
- A pack can have a second sheet (`detailsSheet`) drawn on top of the first, which stays untouched
  when the body is recoloured, and the body's opacity can be changed.
- Hit testing reads a small alpha mask of the sheet instead of the full-size bitmap, and the
  full-size image is only kept for packs that use eye tracking.
- The body can be drawn as real glass that shows the desktop behind it, bent and magnified the
  way a lens bends it. That is not SpriteKit's doing (`Sources/DesktopPet/Glass/` is this
  project's own code and is not derived from OceanPet): a Metal pane under the sprite view draws
  the body from a picture of the screen, which Screen Capture Kit takes of the area around the
  window once the user has allowed it. Two changes in the engine serve it: `PetScene` changes
  frames itself and tells the glass the shape the body is drawn in while the pet is glass, and
  `PetWindowController` holds the pane and starts and stops the capture. Where the window server
  allows it, the bending is instead left to the window server itself, by a displacement map under
  the window (`WindowServerGlass.swift`), and no picture of the screen is taken at all; the capture
  is then only a fallback the user can turn on.
- The sheets are loaded at the resolution the pet's size can show (`PetScene.SheetDetail`), and
  loaded again when it changes, instead of always at the full resolution of the stored sheets. This
  cuts the graphics memory for a small pet by several times over.
- The pet can say things in a speech bubble over its head (`MessageBubble.swift`,
  `PetSpeech.swift`): `PetScene.speechAnchor` says where the bubble points and
  `PetWindowController.say` puts it up.
- The pet answers being handled: it looks startled while carried, is dizzy after being shaken
  hard (`ShakeCounter`), slides on along the ground when thrown, enjoys being stroked by the
  pointer (`StrokeDetector`) and gets cross when poked too often. The visual states `carried`,
  `dizzy`, `petted`, `annoyed` and `yawning` were added for this.
- It blinks at moments of its own (`blinkFrame` in the manifest) instead of on the idle cycle's
  beat, its hops and sways scale with its size, and a small pet's face is shown a little larger.
  What it does by itself was changed: looking around, stretching, sighing and yawning instead of
  random puzzled or talking looks, and walks that pause at the far end and often head towards the
  pointer.
- It keeps hours (`DayRhythm`): quieter and yawning in the evening, dozing late at night when left
  alone. Each mood has a body shape of its own, and changing mood gives a wobble.
- The bundled character and the tests that describe it were replaced.

### Source code license

```
MIT License

Copyright (c) 2026 OceanPet contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Artwork and sounds

No artwork or sounds from OceanPet are included. The default character "果冻" (the jelly, drawn
as a piece of translucent glass), the app icon and the menu bar icon are original and are drawn by
`scripts/art/make_jelly.py`. The sound effects are synthesised by `scripts/art/make_sounds.py`;
nothing is recorded.
