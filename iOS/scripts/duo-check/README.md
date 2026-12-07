# Duo indicator check

`DuoIndicator` (Packages/NotchSync/Sources/NotchDesign/DuoIndicator.swift) copies the "Duo" status
indicator in Droppy's iPhone app. NotchApp's Duo Glance and NotchApp Pocket's battery both draw it. These scripts render it on the Mac at the reference scale (a 123 px ring) and diff it,
pixel by pixel, against Droppy's screenshot.

1. Get the reference (not committed: it's Droppy's image):
   `curl -sLo ref.webp https://getdroppy.app/assets/ios/cl-folded-dark-1574-20261118.webp` (and
   `cl-folded-1574-20261118.webp` for light), convert with `sips -s format png`, then crop the
   indicator: `sips -c 250 220 --cropOffset 310 1230 <png> --out crop-dark.png` (crop-light.png).
2. Compare: `swiftc -O -parse-as-library -o duo ../../../Packages/NotchSync/Sources/NotchDesign/DuoIndicator.swift main.swift && ./duo <folder with the crops>`.
   It prints the mean error per part and writes compare-*.png: yours, Droppy's, the difference.
3. Tune: the same with `tune.swift` instead of `main.swift`. It searches the geometry for the best
   fit and prints the values for `DuoIndicator.Geometry`.

On 2026-12-01 the mean error was 1.0 for the arc, 2.0 for the bolt and 0.2 for the dots (of 255),
about the compression noise in the screenshot. The harness places the ring's centre where
Droppy's is (112.5, 160.47): a placed view is rounded to whole pixels, so a half-pixel difference
there shows up as error that isn't in the shape. Since 2026-12-06 the indicator is drawn with
shapes rather than a Canvas (a Canvas cost the closed notch ~190 MB of graphics memory at launch):
the arc and dots are unchanged, while the bolt, now a placed view on whole pixels, measures 3.2
(dark) and 3.3 (light) instead of 2.0 and 2.2. The middle glyph is each app's own: the Mac's Wi-Fi at 48 px, NP's laptop at 36 px (the
width Droppy's Wi-Fi draws at).
