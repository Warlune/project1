# Synthetic Core Image calibration

This small Swift probe measures Apple's filter behavior on generated images. It reads no private key and no challenge screenshot. It has not been run or compiled on this Windows host.

## One run on a Mac

From this directory:

    swift Probe.swift artifacts

The run writes seven PNGs plus manifest.json, including macOS and Swift versions. For a GitHub Actions run, copy this directory's contents to the root of a repository you can write to, create branch `codex-coreimage-probe-20270101`, and push both files in one commit. The workflow runs only on a push to that branch that changes these files, and uploads only generated artifacts. No repository was changed or workflow dispatched while preparing this probe.

## What the images measure

- coordinate_input.png encodes each source pixel's x and y coordinates in RGB. hex_scale_19.png and hex_scale_59.png apply CIHexagonalPixellate with center (256, 256). Their cell boundaries and colors can reveal the grid mapping and sample locations.
- step_input.png is a black/white vertical step. gaussian_radius_19_default.png and gaussian_radius_59_default.png show the edge spread from CIGaussianBlur; fitting a center-row profile gives an empirical blur width.
- gaussian_radius_19_unmanaged.png renders the same blur with Core Image color management disabled. Comparing it with the default tests the gamma/linear-light assumption.

The coordinate code uses R = x mod 256, G = y mod 256, and B for high coordinate bits plus a checksum. A cell whose RGB matches an input pixel is consistent with a point sample. Averaging and color conversion can sometimes produce plausible codes, so match whole cell regions and the saved input rather than treating a single RGB value as proof.

This identifies how the filters run on that Mac and macOS version. It does not establish the challenge author's app, filter settings, source font, selection crop, or X's JPEG processing.

API references: [Core Image working color space](https://developer.apple.com/documentation/coreimage/cicontextoption/workingcolorspace), [hexagonal pixelate](https://developer.apple.com/documentation/coreimage/cihexagonalpixellate), [Gaussian blur](https://developer.apple.com/documentation/coreimage/cigaussianblur), [bitmap CIImage](https://developer.apple.com/documentation/coreimage/ciimage/init%28bitmapdata%3Abytesperrow%3Asize%3Aformat%3Acolorspace%3A%29).

