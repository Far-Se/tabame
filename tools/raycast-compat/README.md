# Raycast extension compatibility (prototype)

This prototype runs extensions from [raycast/extensions](https://github.com/raycast/extensions) as
ordinary Tabame Node plugins. Design, API coverage, test results and the roadmap are in
[`docs/raycast-compat.md`](../../docs/raycast-compat.md).

```powershell
npm install
npm run build                        # dist\raycast-host.js (host + @raycast/api + React)
npm test                             # protocol smoke test against test\fixture
node src\cli.js info <extension>
node src\cli.js install <extension> [--plugins-dir <dir>] [--force]
node src\cli.js build <extension folder>
```

It needs Node.js 22 or newer with npm. `install` writes to `%LOCALAPPDATA%\Tabame\plugins\raycast-<extension>`.
Set `GITHUB_TOKEN` to raise GitHub's limit of 60 API calls an hour. Each install uses two calls.
