# Third-party notices for tools/mathjax

Cairn UI R4.4 uses the following unmodified third-party runtime components for
optional MathJax 4 math typesetting. They are installed through npm into
`tools/mathjax/node_modules` and are not committed to Git.

## MathJax 4 (npm package `mathjax` 4.1.3)

- Copyright: MathJax Consortium
- License: Apache License, Version 2.0
- Source: https://github.com/mathjax/MathJax
- Distribution: https://www.npmjs.com/package/mathjax
- License text: `node_modules/mathjax/LICENSE` (also reproduced by MathJax in
  standard Apache-2.0 form). Redistribution requires preserving the copyright
  and license notice and any NOTICE content shipped with the package.

## MathJax New Computer Modern font (`@mathjax/mathjax-newcm-font` 4.1.3)

- Copyright: MathJax Consortium / New Computer Modern contributors
- License: Apache License, Version 2.0 (as declared by the package metadata)
- Source: https://github.com/mathjax/MathJax-fonts
- The package contains the vector metrics and path/outline data used for local
  SVG generation. Packaging must ship the accompanying license/notice text.

## Node.js

Node.js (v20+; validated with v24.24.0) is used as the local JavaScript runtime
for the persistent MathJax worker. Node.js is licensed under the MIT license
plus third-party notices:
https://github.com/nodejs/node/blob/main/LICENSE . Cairn UI does not bundle
Node.js in this round; deployment options (portable Node runtime / bundled
resources / embedded engine / fully native replacement) are surveyed in
`docs/MATHJAX-INTEGRATION.md`.
