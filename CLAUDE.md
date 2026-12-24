# Building

- Run `./build.sh [DATE]` in the background; the log is `$WORK/build.log`. If `/opt/munch` is missing, run `./setup.sh` first.
- Use the BakaSU version the user names (`BAKASU_REF`), else the default. A newer kernel side needs a matching manager app.
- When it stops with an error, see "If build.sh stops" in `README.md`. Do not bypass its checks.
- After a build: send the user the boot image from `out/`, then add the build record as `README.md` describes.
- Commit everything a fresh clone needs. Containers get wiped; `/opt/munch`, `work/` and `out/` are not in git.
- Commit and push directly to `main`, no branches or pull requests. The owner is the only user and rewinds with tags.
