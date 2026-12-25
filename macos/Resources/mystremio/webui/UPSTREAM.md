# Web interface

Built from [Stremio Web](https://github.com/Stremio/stremio-web) 6.3.2 (commit `5306f4e313507`) with
MyStremio's pages and changes added to the source. It is not a stock Stremio build.

To rebuild it, run `macos/webui-src/build.sh <folder with that Stremio Web commit>`.

- `macos/webui-src/apply.py` makes the changes to Stremio's files and stops if one no longer fits.
- `macos/webui-src/mystremio/` holds the added pages, the dynamic hero and their styles.
- `mystremio-preboot.js` is a copy of `modules/custom_preboot.js`. Do not edit it by hand.

The interface modules find parts of the details page by the fixed class names that `apply.py` adds, such as
`streams-list-container`. Keep those names when moving to a newer Stremio Web.
