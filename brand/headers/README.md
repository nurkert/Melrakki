# Section banners

`tool/generate_headers.py` draws these files; do not edit them by hand. Every title has a version for light pages and one for dark pages, both with a transparent background.

- **New banner:** add one line to `BANNERS` in the script, run it, and paste the heading that `--heading` prints. `--check` compares the pictures and every heading that uses one.
- **Letters:** drawn for this project as centre lines with a round pen, after the wordmark in `brand/title.svg`. No font is used, so no font licence applies.
- **Colours and fox:** taken from `brand/title.svg` and `brand/logo.svg`.
- **Headings stay real:** the picture sits inside a normal Markdown heading. Its alternative text is the title. The same title follows in an `<rp>` element, which browsers neither show nor read aloud. GitHub's Markdown API builds the section link from it. **Known limit:** `<rp>` outside `<ruby>` is not valid HTML, so a viewer that drops unknown tags or has no browser styles may show the title twice.
