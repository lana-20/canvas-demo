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

## Contents

Live coordinate demo · 5-command quickstart · the 7 techniques · distrust-success-messages
· research positioning with measured determinism data (190× noise-to-signal) · the 13
defects · gotchas. All figures were run before publishing.
