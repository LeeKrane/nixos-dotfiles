# The npm tarball has no dependencies, so it is installed as-is instead of through
# buildNpmPackage.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeBinaryWrapper,
  nodejs_22,
}:
let
  binaryRelease = "bin-v5.1.0";
  arch =
    {
      x86_64-linux = "amd64";
      aarch64-linux = "arm64";
    }
    .${stdenvNoCC.hostPlatform.system};
  # sha256 from the release's checksums.txt
  binaryHashes = {
    amd64 = {
      caveman-proxy = "sha256-gXbqNeJoE+tqpcSqPh3HwOH0CNpo25N+pIoJuzO0O1M=";
      caveman-engine = "sha256-QOhknha9Hc5W5qqeW0Hq29fd1Qt1TDfq8T6ZQ8JpPBE=";
      caveman-mcp = "sha256-KB91Pp8eBZlzBuOi06iafFmPdAx/JUNmWKa3vgTtH80=";
      cavemem = "sha256-74wgYqxWG2XGwgyqVjpq6X4kQM7sFvsqI/HljgtXQ+E=";
      caveman-shrink = "sha256-/71RScpyql74FpybdwdpkgUUaGSsy9WB49iumQjRnqE=";
    };
    arm64 = {
      caveman-proxy = "sha256-do8VT5jEpXwkl4jjxImQafTnY8h74nBLIAmbpZIidlA=";
      caveman-engine = "sha256-fS2XQQqOB1cZ6tBXJa/IBNUWR9xSyl/9Us/8IQkmPY0=";
      caveman-mcp = "sha256-+WaMpAxScgrg2P8L4iiwRCaDv4vjzHQmf1T5aqYKNTQ=";
      cavemem = "sha256-bFUpAcSIdFMxHZ3YsWbvEyM/9HLUDIF9W2Ltf9sJ+nk=";
      caveman-shrink = "sha256-VBP634OmJO67i59RV8FFbvw3KfTG8LgXOqDd8n4NXNc=";
    };
  };
  goBinaries = lib.mapAttrs (
    name: hash:
    fetchurl {
      url = "https://github.com/JuliusBrussee/caveman/releases/download/${binaryRelease}/${name}_linux_${arch}";
      inherit hash;
    }
  ) binaryHashes.${arch};
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "caveman-cli";
  version = "5.1.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/@caveman-ai/cli/-/cli-${finalAttrs.version}.tgz";
    hash = "sha512-yLKXjT3N4tqO+2APLJSdqg/hXd3Cuwp8Wi1sZv7TaxTO9jENdyKSDTOmY++CDxTlfwX/OjBK9pdUPn1/c7gkHQ==";
  };

  nativeBuildInputs = [ makeBinaryWrapper ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    dest=$out/lib/node_modules/@caveman-ai/cli
    mkdir -p $dest
    cp -r package.json dist $dest/

    mkdir -p $out/bin
    ${lib.concatStrings (
      lib.mapAttrsToList (name: src: "install -Dm755 ${src} $out/bin/${name}\n") goBinaries
    )}

    for bin in caveman cave; do
      makeWrapper ${lib.getExe nodejs_22} $out/bin/$bin \
        --add-flags $dest/dist/index.js \
        --set CAVEMAN_TELEMETRY 0 \
        --prefix PATH : $out/bin
    done

    runHook postInstall
  '';

  meta = {
    description = "Caveman CLI: local context compression wrapper for coding agents";
    homepage = "https://github.com/JuliusBrussee/caveman";
    license = lib.licenses.mit;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = with lib.sourceTypes; [
      fromSource
      binaryNativeCode
    ];
    mainProgram = "caveman";
  };
})
