# PeekMac

PeekLut-like color grading app for macOS (v1: Grade editor).
Open photo/video, import .cube/HaldCLUT LUTs, grade with LUT intensity,
Balance, Light, HDR Grade, Color Wheels, Tone Wheels, Curves, HSL Color
Mixer, Details, Film Look and Film Effects (grain/halation/bloom/vignette).
Live RGB histogram, before/after wipe, export photo/video and export the
grade as a .cube LUT (33/64/65).

Build: GitHub Actions (macos-14) -> unsigned .app zip artifact, ad-hoc
signed. First launch: right-click -> Open. Or locally: `xcodegen generate`
then open PeekMac.xcodeproj in Xcode.

Not in v1: timeline editor, masks/layers, shot match, crop.
Bundled looks are original procedural transforms; import your own LUTs.
