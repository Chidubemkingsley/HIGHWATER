# HIGHWATER browser explorer

The interactive backtest explorer lives natively at `/explorer`
(`app/(site)/explorer/page.js`) and as a dependency-free fallback at
`public/explorer.html` (mirrored from `explorer.html`). Both load
`public/explorer-data.bin` and `public/explorer-meta.json`, then re-price every
swap in the committed 7-day tape (91,474 swaps) with sliders for epoch length,
curated half-width, pool-liquidity share and performance fee.

Serve over HTTP (it fetches JSON/bin, so `file://` will not work):

```bash
cd frontend/public && python3 -m http.server 8000
# open http://localhost:8000/explorer.html
```

It is also exported into `frontend/out/explorer.html` by `npm run build` and linked
from `/evidence`. Regenerate the binary whenever the tape or `backtest/compare.py`
changes:

```bash
cd .. && python3 backtest/export_explorer.py
```

`backtest/compare.py` is the number of record.
