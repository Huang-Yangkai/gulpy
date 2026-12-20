# Third-party notices

## OceanPet

These parts of the project are derived from
[OceanPet](https://github.com/cpp285/OceanPet) at commit
`f6424669d1b887bb513e9e26ed9996fb855d764c`:

- `Sources/DesktopPet/PetEngine/` and `Sources/DesktopPet/Resources/Characters/`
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
- Only one bundled character is shipped, and the tests were adjusted for that.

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

### Bundled character artwork

The artwork in `Sources/DesktopPet/Resources/Characters/` is **not** covered by the MIT
license. Upstream provides it only for personal, non-commercial experimentation, and the
characters belong to their respective rights holders. It is a stand-in for development:
replace it with original or properly licensed artwork before distributing this app.
