# Test pictures: sources and licences

The five pictures the print validation assistant offers. The three from Wikimedia Commons were
cropped to 3:2, scaled to 1800 x 1200 pixels and re-tagged with an equivalent sRGB profile by
`scripts/make-test-photos.py` (crop positions are in the script); the originals are not kept here.

| File | What it tests | Author | Source | Licence |
|---|---|---|---|---|
| `portrait-leaves.png` | Light skin and real greens; an Adobe RGB source; a portrait-oriented sheet | — | Provided by the project owner as free of copyright | Free of copyright |
| `portrait-flowers.png` | Deep skin; saturated reds, pinks and leaves | Autumn Goodman | [Wikimedia Commons: Mother Nature, Summer (Unsplash).jpg](https://commons.wikimedia.org/wiki/File:Mother_Nature,_Summer_(Unsplash).jpg) | CC0 1.0 (published on Unsplash before 5 June 2017) |
| `landscape.png` | A sky from storm grey to deep blue, cloud highlights, wheat ochres | Martin Falbisoner | [Wikimedia Commons: Tuscan Landscape 6.JPG](https://commons.wikimedia.org/wiki/File:Tuscan_Landscape_6.JPG) | Creative Commons Attribution-ShareAlike, version as given on the file page. This cropped and scaled version is distributed under the same licence. |
| `market.png` | Saturated reds, oranges and yellows beyond the printer's gamut | Anne Preble | [Wikimedia Commons: Fresh From the Market (Unsplash).jpg](https://commons.wikimedia.org/wiki/File:Fresh_From_the_Market_(Unsplash).jpg) | CC0 1.0 (published on Unsplash before 5 June 2017) |
| `pattern.png` | Hue ramps to the most saturated colours, skin and sky gradients, neutral ramp and wedge, shadow and highlight steps, the ColorChecker Classic | This project | Rendered by `scripts/make-pattern-chart.py` | Same as the project |

The licence of the landscape applies to that picture only, not to the code of the app.
