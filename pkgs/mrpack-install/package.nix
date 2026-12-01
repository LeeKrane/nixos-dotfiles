{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "mrpack-install";
  version = "0.23.0-beta";

  src = fetchurl {
    url = "https://github.com/nothub/mrpack-install/releases/download/v${finalAttrs.version}/mrpack-install_${finalAttrs.version}_linux_amd64.tar.gz";
    hash = "sha256-JkJYgPs1S4TAViJavWVeDE5Obrvi3uyqykz/qXcHJaQ=";
  };

  sourceRoot = ".";
  installPhase = "install -Dm755 mrpack-install $out/bin/mrpack-install";

  meta = {
    description = "Modrinth modpack server installer";
    homepage = "https://github.com/nothub/mrpack-install";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "mrpack-install";
  };
})
