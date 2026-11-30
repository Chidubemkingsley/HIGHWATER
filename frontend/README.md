# HIGHWATER browser explorer

`explorer.html` is a dependency-free static page that loads `public/explorer-data.bin`
and `public/explorer-meta.json`, then re-prices every swap in the committed tape with
sliders for epoch length, curated half-width, pool-liquidity share and performance fee.

Serve over HTTP (it fetches JSON/bin, so `file://` will not work):

```bash
cd frontend && python3 -m http.server 8000
# open http://localhost:8000/explorer.html
```

Regenerate the binary whenever the tape or `backtest/compare.py` changes:

```bash
cd .. && python3 backtest/export_explorer.py
```

`backtest/compare.py` is the number of record.
