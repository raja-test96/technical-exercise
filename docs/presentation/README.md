# Presentation deck

- **`technical-exercise-v4.pptx`**: 17 slides, 16:9, speaker notes with timings on every slide. Every number on the
  slides comes from [../../security/evidence/](../../security/evidence/).
- **`build-deck.js`**: the generator (pptxgenjs). Edit it and rebuild, or edit the .pptx directly in PowerPoint.
  The deck uses theme colours and named layouts (`DARK_TITLE`, `CONTENT`), so restyling in PowerPoint works.

Run-of-show, live-demo checklist and fallbacks: [../presentation.md](../presentation.md). Likely questions: [../interview-qa.md](../interview-qa.md).

Rebuild (Docker, no local Node needed):

```bash
# image with node + pptxgenjs@3.12.0 (+ LibreOffice/poppler for previews)
docker run --rm -v "$PWD":/repo -v <pptx-skill-dir>:/skill:ro -w /repo/docs/presentation <image> node build-deck.js
```
`APPLY_THEME` can point at any copy of `apply_theme.js`, which writes the theme colours into the saved deck.
