These two patches are copied unchanged from radv-xclipse (Mesa RADV for Samsung Xclipse GPUs),
commit 1fb017b, `subprojects/packagefiles/`, where `subprojects/libdrm.wrap` applies them to
libdrm 2.4.133. radv-xclipse and libdrm are MIT licensed; the copyright and license notices are
in their own source trees (libdrm's `COPYING`, radv-xclipse's `LICENSE`/`docs/license.rst`).

`ios-s24/crosvm/libdrm-amdgpu.sh` applies them to the host-side libdrm that virglrenderer's
amdgpu context uses on the S24.
