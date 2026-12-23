// SPDX-License-Identifier: AGPL-3.0-or-later
/** Reads brand.yaml, which holds flat "key: value" lines only. */
export function parseBrand(text) {
  const brand = Object.fromEntries(
    text.split('\n').filter((line) => /^\w+: /.test(line)).map((line) => [line.slice(0, line.indexOf(':')), line.slice(line.indexOf(':') + 1).trim()]),
  );
  for (const key of ['name', 'short_name', 'website', 'repository']) {
    if (!brand[key]) throw new Error(`brand.yaml has no ${key}`);
  }
  return brand;
}
