# Article source

`canvas-walkthrough.html` is the source for the published artifact:

**https://claude.ai/code/artifact/ecd2d59f-284d-49a6-b8c4-afb656ce29b9**

Private by default; share from the artifact page's share menu.

## Updating it

The artifact is body-content only — no `<!doctype>`, `<html>`, `<head>` or `<body>`
wrapper. Those are added at publish time.

From a new conversation, publish this file **and pass the URL above as `url`**, or the
redeploy mints a new URL instead of updating this one.

To preview locally, wrap it first:

```sh
python3 -c "
body = open('canvas-walkthrough.html').read()
open('/tmp/preview.html','w').write('<!doctype html><html><head><meta charset=utf-8>'
  '<meta name=viewport content=\"width=device-width,initial-scale=1\">'
  '<style>*{margin:0;padding:0}</style></head><body>' + body + '</body></html>')"
vibium go "file:///tmp/preview.html"
```

## Figures

Five figures are inlined as base64 data URIs — the Artifact CSP blocks external hosts, so
nothing can be linked. Originals are in `figures/`, all palette-quantised to keep the page
under ~130 KB total:

| File | Shows |
|---|---|
| `fig-deadzone.png` | C1 to scale — toast viewport overlapping the canvas by 280×23 px |
| `fig-noise.png` | two identical runs + every differing pixel — the 190× noise claim |
| `fig-offline.png` | C11 rendered at 3×, paired with the ASCII map in the text |
| `fig-scene.png` | star + heart — the coordinate mapping round-tripping |
| `fig-mobile.png` | C10 at 390×844 |

To change one: edit the PNG in `figures/`, re-encode with
`base64 -i figures/fig-x.png`, and replace the matching `data:image/png;base64,…` blob.
Keep them palette-quantised (`Image.convert('P', palette=ADAPTIVE, colors=32..64)`) — canvas
captures have few colours and shrink 5–10×.

## Contents

Live coordinate demo · 5-command quickstart · the 7 techniques · distrust-success-messages
· research positioning with measured determinism data (190× noise-to-signal) · the 13
defects · gotchas. All figures were run before publishing.
