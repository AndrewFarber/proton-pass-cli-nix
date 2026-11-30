# Repackages Proton's official prebuilt Pass CLI (a static-ish Rust binary
# that links only glibc and libgcc_s) for Nix.
# Version and checksums live in sources.json, bumped by .github/workflows/update.yml.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  installShellFiles,
  makeBinaryWrapper,
  versionCheckHook,
}:

let
  sources = lib.importJSON ./sources.json;

  # Unlisted systems fall back to an arbitrary entry so `name`, `version` and
  # `meta` still evaluate; `meta.platforms` then rejects the package with
  # Nix's usual unsupported-platform error instead of a hard `throw`.
  source = sources.${stdenv.hostPlatform.system} or sources.x86_64-linux;
in
stdenv.mkDerivation {
  pname = "proton-pass-cli";
  inherit (source) version;

  src = fetchurl {
    inherit (source) url;
    hash = "sha256:${source.sha256}";
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  nativeBuildInputs = [
    autoPatchelfHook
    installShellFiles
    makeBinaryWrapper
  ];

  # libgcc_s.so.1 (unwinding); everything else is glibc. The Secret Service
  # keyring is reached over D-Bus by a pure-Rust client, so no libsecret or
  # libdbus is needed at runtime.
  buildInputs = [ (lib.getLib stdenv.cc.cc) ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/libexec/pass-cli
    runHook postInstall
  '';

  # autoPatchelf normally runs as a postFixup hook, which may come after our
  # postFixup; run it first ourselves so the binary works for the completions.
  dontAutoPatchelf = true;

  # The binary is read-only in the Nix store, so its self-update (`pass-cli
  # update`) can't work: turn off the update check, as nixpkgs does. Users can
  # still override it.
  postFixup = ''
    autoPatchelf $out
    makeWrapper $out/libexec/pass-cli $out/bin/pass-cli \
      --set-default PROTON_PASS_NO_UPDATE_CHECK 1
  ''
  + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    export HOME=$TMPDIR
    for shell in bash fish zsh; do
      $out/bin/pass-cli completions $shell >pass-cli.$shell
    done
    installShellCompletion pass-cli.{bash,fish,zsh}
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "Proton Pass command-line interface, from Proton's official prebuilt binary";
    homepage = "https://proton.me/pass";
    downloadPage = "https://protonpass.github.io/pass-cli/";
    changelog = "https://github.com/protonpass/pass-cli/blob/main/CHANGELOG.md";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames sources;
    mainProgram = "pass-cli";
  };
}
