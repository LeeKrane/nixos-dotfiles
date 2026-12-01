_final: prev: {
  haskellPackages = prev.haskellPackages.override (old: {
    overrides = prev.lib.composeExtensions (old.overrides or (_: _: { })) (
      _: hs:
      prev.lib.optionalAttrs (prev.lib.versionAtLeast hs.ghc.version "9.12") {
        spdx = prev.haskell.lib.doJailbreak hs.spdx;
        language-docker = prev.haskell.lib.doJailbreak hs.language-docker;
      }
    );
  });
}
