"use strict";

// Bundles the host, the @raycast/api shim, React and the reconciler into one
// dependency-free file that is copied into every installed extension folder.

const path = require("path");
const esbuild = require("esbuild");

esbuild
  .build({
    entryPoints: [path.join(__dirname, "src", "host.js")],
    outfile: path.join(__dirname, "dist", "raycast-host.js"),
    bundle: true,
    platform: "node",
    format: "cjs",
    target: "node18",
    define: { "process.env.NODE_ENV": '"production"' },
    legalComments: "linked",
    logLevel: "info",
  })
  .catch(() => process.exit(1));
