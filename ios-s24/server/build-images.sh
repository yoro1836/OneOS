#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# One-step iOS image build for the S24 port, for your own Linux server (arm64, e.g. an
# Oracle Cloud Ampere A1, or x86_64). Run it, as yourself, with one line:
#   bash <(curl -fsSL https://raw.githubusercontent.com/yoro1836/OneOS/oneos/ios-s24/server/build-images.sh)
# What it does:
#   1. checks the machine (arm64 or x86_64, 4 KiB pages, disk space, Docker),
#   2. offers to install Docker and git if they are missing (asks first, uses sudo),
#   3. gets or updates this repository's oneos branch in ~/oneos-ios-s24,
#   4. builds, in the background, the UEFI loaders and then build-oneios.sh --s24 --stage all.
#      That fetches the iOS 27 IPSW parts from Apple's own servers onto this machine and builds
#      os.img, systemos.img, app.img, data.seed and droidvm-disk.img,
#   5. copies those five files to ~/oneos-ios-images when it is done.
# Run it again at any time: while the build runs it shows progress, afterwards the result.
# Apple's files stay on this server only. Never commit them, upload them or put them in CI.
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/yoro1836/OneOS.git}"
BRANCH="${BRANCH:-oneos}"
DIR="${ONEOS_DIR:-${HOME}/oneos-ios-s24}"
OUTDIR="${ONEOS_OUT:-${HOME}/oneos-ios-images}"
LOG="${DIR}.build.log"
PIDF="${DIR}.build.pid"
# The image step alone needs about 34 GiB free when it starts (oneios-tool's own count: Apple's 10.6 GiB parts,
# room for their decrypted images, the Data seed); the kernel build needs a few more. The tool checks its own
# need again before it downloads anything big, and stops with the exact numbers if there is not enough.
NEED_GB=38

say() { printf '==> %s\n' "$*"; }
ask() { local a; read -r -p "$1 [y/N] " a </dev/tty || true; [ "${a}" = y ] || [ "${a}" = Y ]; }

# Already running or finished?
if [ -f "${PIDF}" ] && ps -p "$(cat "${PIDF}")" >/dev/null 2>&1; then
    say "The build is running. Last lines of ${LOG}:"
    tail -n 15 "${LOG}"
    exit 0
fi
if [ -f "${OUTDIR}/.done" ]; then
    say "Done earlier. Your images are in ${OUTDIR}:"
    ls -lh "${OUTDIR}"
    echo "Copy them to the phone's Download/oneos-ios folder, then press the module's Action button."
    echo "To build again, delete ${OUTDIR}/.done and run this once more."
    exit 0
fi

if [ -f "${LOG}" ] && [ ! -f "${OUTDIR}/.done" ]; then
    say "The last build stopped before the end. Last lines of ${LOG}:"
    tail -n 25 "${LOG}"
    echo "Everything already built or downloaded is reused (builder, sources, toolchain, 24 MB of kernel inputs)."
    echo "Apple's big download (10.6 GiB) only starts at the image step and is kept if a later step stops."
    ask "Start it again?" || exit 1
    mv -f "${LOG}" "${LOG}.prev"
fi

# 1. The machine.
ARCH="$(uname -m)"
case "${ARCH}" in aarch64|x86_64) ;; *) echo "ERROR: ${ARCH} is not supported (arm64 or x86_64 only)." >&2; exit 1 ;; esac
PAGE="$(getconf PAGESIZE)"
if [ "${PAGE}" != "4096" ]; then
    echo "WARNING: this kernel uses ${PAGE}-byte pages. Android's arm64 NDK r31 beta has known"
    echo "         problems with larger pages. Ubuntu 24.04 (4 KiB pages) is the tested choice."
    ask "Go on anyway?" || exit 1
fi
mkdir -p "$(dirname "${DIR}")"

# 2. Docker and git.
need=()
command -v git >/dev/null 2>&1 || need+=(git)
command -v docker >/dev/null 2>&1 || need+=(docker.io)
if [ "${#need[@]}" -gt 0 ]; then
    if command -v apt-get >/dev/null 2>&1; then
        say "Missing: ${need[*]}"
        ask "Install them now with sudo apt-get?" || { echo "Install ${need[*]} yourself, then run this again."; exit 1; }
        sudo apt-get update && sudo apt-get install -y "${need[@]}"
    else
        echo "ERROR: missing ${need[*]}; install them with your system's package manager, then run this again." >&2
        exit 1
    fi
fi
DOCKER=(docker)
if ! docker info >/dev/null 2>&1; then
    if sudo -n docker info >/dev/null 2>&1 || sudo docker info >/dev/null 2>&1; then
        DOCKER=(sudo docker)
        say "Docker needs sudo here; the build will use sudo docker."
    else
        echo "ERROR: Docker is installed but not running. Try: sudo systemctl start docker" >&2
        exit 1
    fi
fi

# Disk: what is still needed, minus Apple's parts that are already downloaded here.
IN="${DIR}/out/ios/src/OneiOS/inputs/24A446"
HAVE_GB=0
[ -d "${IN}" ] && HAVE_GB="$(du -sk "${IN}" 2>/dev/null | awk '{print int($1/1048576)}' || true)"
FREE_GB="$(df -Pk "$(dirname "${DIR}")" | awk 'NR==2 {print int($4/1048576)}')"
NEED_LEFT=$(( NEED_GB - HAVE_GB )); [ "${NEED_LEFT}" -lt 4 ] && NEED_LEFT=4
say "Disk: ${FREE_GB} GB free; Apple's parts already here: ${HAVE_GB} GB; still needed: about ${NEED_LEFT} GB."
if [ -d "${DIR}/out" ]; then
    echo "    Sizes so far:"
    du -sh "${IN}" "${DIR}/out/ios/src/OneiOS/out" "${DIR}/out/ios/src/OneiOS/external" "${DIR}/out/ios/sdk" 2>/dev/null | sed 's/^/      /' || true
    "${DOCKER[@]}" system df 2>/dev/null | sed 's/^/      /' || true
fi
if [ "${FREE_GB}" -lt "${NEED_LEFT}" ] && "${DOCKER[@]}" info >/dev/null 2>&1; then
    # Docker's build cache and old untagged builder images are safe to clear: the builder image stays,
    # and the cache only matters again if the Dockerfile changes.
    echo "    Docker can give back its build cache and old untagged images (the builder image stays):"
    "${DOCKER[@]}" system df 2>/dev/null | awk 'NR==1 || /Build Cache|Images/' | sed 's/^/      /' || true
    if ask "Clear Docker's build cache and old untagged images now?"; then
        "${DOCKER[@]}" builder prune -af >/dev/null 2>&1 || true
        "${DOCKER[@]}" image prune -f >/dev/null 2>&1 || true
        FREE_GB="$(df -Pk "$(dirname "${DIR}")" | awk 'NR==2 {print int($4/1048576)}')"
        say "Now ${FREE_GB} GB free."
    fi
fi
if [ "${FREE_GB}" -lt "${NEED_LEFT}" ]; then
    echo "WARNING: ${FREE_GB} GB free, about ${NEED_LEFT} GB still needed (Apple's 10.6 GiB parts and their decrypted"
    echo "         images, about 34 GiB at the image step when nothing is downloaded yet, plus the kernel build)."
    echo "         If you go on, the image tool stops before its download when the space is short."
    ask "Go on anyway?" || exit 1
fi

# 3. The repository.
if [ -d "${DIR}/.git" ]; then
    say "Updating ${DIR} (${BRANCH})..."
    git -C "${DIR}" fetch --depth 1 origin "${BRANCH}"
    git -C "${DIR}" checkout -q -B "${BRANCH}" FETCH_HEAD
else
    say "Getting ${REPO_URL} (${BRANCH}) into ${DIR}..."
    git clone --depth 1 --branch "${BRANCH}" "${REPO_URL}" "${DIR}"
fi

# 4. The build, in the background so a closed SSH window does not stop it.
#    When Docker needs sudo, the whole build runs under one sudo, so it never stops for a password later.
ME="$(id -u):$(id -g)"
cat > "${DIR}.build.sh" <<RUN
#!/usr/bin/env bash
set -euo pipefail
cd "${DIR}"
echo "==> \$(date) UEFI loaders (UniXNU.efi, DarwinBoot.efi)"
bash ios/scripts/build-uefi-loaders.sh --docker
echo "==> \$(date) iOS images, kernel and boot disk (build-oneios.sh --s24 --stage all)"
bash ios/scripts/build-oneios.sh --s24 --stage all
IMG="out/ios/src/OneiOS/out/image-gunyah/\${IOS_BUILD:-24A446}"
mkdir -p "${OUTDIR}"
for f in os.img systemos.img app.img data.seed; do cp -f "\${IMG}/\${f}" "${OUTDIR}/"; done
cp -f out/ios/efi/droidvm-disk.img "${OUTDIR}/"
chown -R "${ME}" "${OUTDIR}" 2>/dev/null || true
touch "${OUTDIR}/.done"
echo "==> \$(date) Finished. Images are in ${OUTDIR}"
RUN
if [ "${DOCKER[0]}" = sudo ]; then
    sudo -v
    sudo nohup setsid bash "${DIR}.build.sh" > "${LOG}" 2>&1 < /dev/null &
else
    nohup setsid bash "${DIR}.build.sh" > "${LOG}" 2>&1 < /dev/null &
fi
echo $! > "${PIDF}"
say "The build started in the background. It takes a long while (hours on a 4-core A1)."
say "You can close this window. Run the same line again to see how it is going."
