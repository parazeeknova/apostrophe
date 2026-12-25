{ pkgs }:
let
  capi = pkgs.callPackage ./_openjoc.nix { capi = true; };
  source = capi.src;
  # Rebase two FFmpeg 9.1 context shifts onto OpenJOC's decoder patch
  # (libastcenc in configure, mpegaudiotabs.o in libavcodec/Makefile).
  openjocFfmpegPatch = pkgs.runCommand "openjoc-ffmpeg-9.1.patch" { } ''
    cp ${source}/integrations/ffmpeg/native/patches/0001-avcodec-add-experimental-libopenjoc-decoder-wrapper.patch "$out"
    substituteInPlace "$out" \
      --replace-fail '@@ -2051,6 +2052,7 @@ EXTERNAL_LIBRARY_NONFREE_LIST="' \
                     '@@ -2051,7 +2052,8 @@ EXTERNAL_LIBRARY_NONFREE_LIST="' \
      --replace-fail $'\n+    libopenjoc\n' \
                     $'\n     libastcenc\n+    libopenjoc\n' \
      --replace-fail 'OBJS-$(CONFIG_LIBMPEGHDEC_DECODER)        += libmpeghdec.o' \
                     'OBJS-$(CONFIG_LIBMPEGHDEC_DECODER)        += libmpeghdec.o mpegaudiotabs.o'
  '';
  ffmpeg = pkgs.ffmpeg.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ openjocFfmpegPatch ];
    buildInputs = old.buildInputs ++ [ capi ];
    configureFlags = old.configureFlags ++ [ "--enable-libopenjoc" ];
    postPatch = (old.postPatch or "") + ''
      # Preserve the Atmos bed and height channels at the PipeWire boundary.
      substituteInPlace libavcodec/libopenjocdec.c \
        --replace-fail '.str = "5.1"' '.str = "7.1.4"'
    '';
  });
  mpv = (pkgs.mpv-unwrapped.override { inherit ffmpeg; }).overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      "${source}/integrations/mpv/patches/mpv-master-openjoc.patch"
    ];
    patchFlags = [
      "-p1"
      "--fuzz=2"
    ];
    buildInputs = old.buildInputs ++ [ capi ];
  });
in
pkgs.mpv.override { mpv-unwrapped = mpv; }
