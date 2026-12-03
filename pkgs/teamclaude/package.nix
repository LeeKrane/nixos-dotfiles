# The npm tarball has no dependencies, so it is installed as-is instead of through
# buildNpmPackage.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeBinaryWrapper,
  nodejs_22,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "teamclaude";
  version = "1.1.32";

  src = fetchurl {
    url = "https://registry.npmjs.org/@karpeleslab/teamclaude/-/teamclaude-${finalAttrs.version}.tgz";
    hash = "sha512-EhEftx6eqIfXoDOknAiVANT7Er2Mg/f8uyTi2ODeasFBTkscLE0W2u8H0WmWXT1AUDDocZWFsjS8+kKpNRmPDw==";
  };

  patches = [ ./quota-inject.patch ];

  nativeBuildInputs = [ makeBinaryWrapper ];

  dontBuild = true;

  doCheck = true;
  nativeCheckInputs = [ nodejs_22 ];
  checkPhase = ''
    runHook preCheck

    QUOTA_SYNC_HTTP=${../../scripts/teamclaude-quota-sync/http.mjs} \
      TEAMCLAUDE_SRC=$PWD/src \
      node --test --test-timeout=20000 ${./quota-inject.test.mjs}

    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    dest=$out/lib/node_modules/@karpeleslab/teamclaude
    mkdir -p $dest
    cp -r package.json src $dest/

    # The store is read-only, so its self-updater could never succeed (TEAMCLAUDE_DISABLE_AUTOUPDATE).
    # Disabling it also stops the daily registry check, the reason SETUP.md
    # sets "autoUpdate": false.
    makeWrapper ${lib.getExe nodejs_22} $out/bin/teamclaude \
      --add-flags --network-family-autoselection-attempt-timeout=5000 \
      --add-flags $dest/src/index.js \
      --set TEAMCLAUDE_DISABLE_AUTOUPDATE 1

    runHook postInstall
  '';

  meta = {
    description = "Multi-account proxy for Claude Code that rotates Team/Enterprise seats on quota";
    homepage = "https://github.com/KarpelesLab/teamclaude";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
    mainProgram = "teamclaude";
  };
})
