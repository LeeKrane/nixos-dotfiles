{
  lib,
  stdenvNoCC,
  makeBinaryWrapper,
  nodejs_22,
}:
stdenvNoCC.mkDerivation {
  pname = "teamclaude-quota-sync";
  version = "0.1.0";
  src = ../../scripts/teamclaude-quota-sync;

  nativeBuildInputs = [ makeBinaryWrapper ];
  nativeCheckInputs = [ nodejs_22 ];

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    node --test --test-timeout=20000 *.test.mjs
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib
    for f in *.mjs; do
      case $f in *.test.mjs) ;; *) cp $f $out/lib/ ;; esac
    done
    makeBinaryWrapper ${lib.getExe nodejs_22} $out/bin/teamclaude-quota-sync --add-flags $out/lib/main.mjs
    runHook postInstall
  '';

  meta.mainProgram = "teamclaude-quota-sync";
}
