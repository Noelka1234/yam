# Public container distribution checklist

Yam's own code is MIT. The scanner uses the locally installed FFprobe and
FFmpeg executables, not a GPL Python library. Bundling either executable still
requires compliance with its license and the licenses of the entire final
container. Publishing remains disabled until this checklist is complete.

For each release and platform:

1. Build the image from the exact Yam commit; record the base image digest,
   final image digest, full Debian binary/source package versions, installed
   Python distributions, and FFmpeg/FFprobe build configuration.
2. Keep the image's Debian copyright files (including dependency notices),
   Python distribution metadata and complete license texts, and the original
   Python and Yam notices. The container CI's `yam-container-notices` artifact
   collects review evidence; it is not itself a complete source release.
3. Review the actual FFmpeg configuration (not a generic upstream assumption):
   Debian may enable GPL components. Retain the matching Debian source
   package, its original source archives, Debian patches and packaging/build
   instructions. Follow the [FFmpeg licensing guidance](https://ffmpeg.org/legal.html).
4. Perform the same corresponding-source review for every included GPL/LGPL or
   other source-obligation component, including the Debian base image and
   libraries bundled into Python wheels (for example the numerical runtime in
   NumPy). Use the exact source versions in the recorded package inventory,
   rather than a link to a moving upstream branch. Preserve build information
   and license notices and provide required source access without charge
   alongside the binary release. Retain source access for as long as required
   by the applicable licenses; a short-lived CI artifact is not sufficient.
5. Review codec/patent considerations for the intended distribution and
   territories. License compliance does not automatically settle patent rights.
6. Verify published notices, source downloads, image manifest and digest for
   every architecture before announcing the image. Verify an anonymous
   `docker pull` only after the owner has approved public publishing.

Recommended release output: revision-pinned image tags; a small Compose
example and documentation; a versioned notice archive, source inventory and
corresponding-source archives or a compliant durable source distribution
method. No user media, config or credentials are part of these artifacts.
