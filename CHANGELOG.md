# Changelog

## [1.4.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v1.3.0...senior-mode--v1.4.0) (2026-12-02)


### Features

* **org:** the senior-org module ([0b452c0](https://github.com/Sycatle/senior-mode/commit/0b452c00ec2cb6d9d7e2d7af3237ab0e1e9ec96a))

## [1.3.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v1.2.0...senior-mode--v1.3.0) (2026-12-02)


### Features

* **ui:** the senior-ui module ([ab88a16](https://github.com/Sycatle/senior-mode/commit/ab88a16dd784f7b49ce921234f889fd77fb86402))

## [1.2.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v1.1.0...senior-mode--v1.2.0) (2026-12-02)


### Features

* **legacy:** the senior-legacy module ([95952f8](https://github.com/Sycatle/senior-mode/commit/95952f8197fae733c0b5640db3bfecab27f132fe))

## [1.1.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v1.0.0...senior-mode--v1.1.0) (2026-12-02)


### Features

* **devops:** the senior-devops module ([fd80e23](https://github.com/Sycatle/senior-mode/commit/fd80e23cb4d773a4ff5101f4dd871675e91f98c2))


### Bug Fixes

* **devops:** start release-please from a Rust or Python project's version ([4bbc61a](https://github.com/Sycatle/senior-mode/commit/4bbc61a3ec96b62169c82fc9d291f7e57728cb60))
* **devops:** work on GitHub Free private repositories ([42517aa](https://github.com/Sycatle/senior-mode/commit/42517aabb6cc52baafe90450cd43abcd4504e63c))
* **install:** put the CLI on the PATH for opencode and Codex ([05db8ea](https://github.com/Sycatle/senior-mode/commit/05db8eae43c519864748969a06b441e0fc2d79e1))

## [1.0.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.9.0...senior-mode--v1.0.0) (2026-12-02)


### ⚠ BREAKING CHANGES

* senior-mode v2 (ADR 0035, ADR 0036): the rigor of a senior engineering team for any harness, without the
  runner. Every v1 command, skill, agent and hook is removed, including the delivery daemon (`serve`, `run`,
  `pick`, `decide`, `notify`); running agents is the harness's job. v1 stays at the tag `senior-mode--v0.9.0`,
  and the features merged into v1 after 0.9.0 were removed with it.

### Features

* **build:** one source, a package per harness: Claude Code, opencode, Codex CLI (generated, unproven) ([45bb7e4](https://github.com/Sycatle/senior-mode/commit/45bb7e4ccc5e427bec9c28d295e9e5343f023244))
* **guard:** the non-negotiable guards in git and in each harness: Conventional commits, the secret scan, no direct push to the default branch ([ce4bcd1](https://github.com/Sycatle/senior-mode/commit/ce4bcd1fef6843121a01ca443dc603d8d6d72927))
* **ticket:** one tool-neutral view of a backlog file or a GitHub Project ([2b0049a](https://github.com/Sycatle/senior-mode/commit/2b0049a36e7af7f7da256a88f8f7bc461c82ece2))
* **skills:** the framing skills: triage, grill, spec, adr, ready, to-tickets, frame ([ae54ab2](https://github.com/Sycatle/senior-mode/commit/ae54ab20a1727f618cd7c1353f83ead5f2aa9429))
* **skills:** delivery: tdd, commit, review and a fresh-context reviewer ([2515f12](https://github.com/Sycatle/senior-mode/commit/2515f1220bf225a58109aa77fa39cd87e747b0d1))
* **skills:** debug and design ([4b4cdbc](https://github.com/Sycatle/senior-mode/commit/4b4cdbcae7d87cbfbcfff2f669575ccf3e031231))
* **skills:** status, docs and retro over the tracker ([0346059](https://github.com/Sycatle/senior-mode/commit/034605980dd88ea6c4950b0b8ac44a7edc9e2122))
* **security:** the senior-security module: a security skill and agent, audit, protected zones, a wider secret scan ([873d6f3](https://github.com/Sycatle/senior-mode/commit/873d6f3ea9dcc7a9ae7e6671639c53cb82ad98b1))
* **tomorrow:** declare method, proofs, boundary and review roles to Tomorrow Code (tomorrow.* version 1) ([48db0df](https://github.com/Sycatle/senior-mode/commit/48db0df4f5010fcadbc07b733e2203ba08f6c716))

### Bug Fixes

* **release:** bump the CLI copy shipped in the core plugin ([d3bdee5](https://github.com/Sycatle/senior-mode/commit/d3bdee5649b368ea442ec38fcb97cbad68d87f3c))

## [0.9.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.8.0...senior-mode--v0.9.0) (2026-11-29)


### Features

* **broker:** broker_allow decides which gh, git push and senior-mode verbs a session may run ([e14d825](https://github.com/Sycatle/senior-mode/commit/e14d82507dfd8513f20e8f0f7693f547b306fb46)), refs [#775](https://github.com/Sycatle/senior-mode/issues/775)
* **check:** a new check warns for a period before it blocks ([b021fc9](https://github.com/Sycatle/senior-mode/commit/b021fc925fe4accb2f24ed592cfc85b8567323b8)), refs [#481](https://github.com/Sycatle/senior-mode/issues/481)
* **check:** cache each check by its input files ([a4442c3](https://github.com/Sycatle/senior-mode/commit/a4442c3de2a3c537c741da3899e8f54ab5a1dc17)), refs [#479](https://github.com/Sycatle/senior-mode/issues/479)
* **check:** checks declare a tier, and check runs tier 2 ([55ea5ca](https://github.com/Sycatle/senior-mode/commit/55ea5cab4629813ecd2657167b5bc98455590e36)), refs [#476](https://github.com/Sycatle/senior-mode/issues/476)
* **check:** code rules engine on the diff (packs, rules.off, tool rules) ([49dd3f0](https://github.com/Sycatle/senior-mode/commit/49dd3f04f944bdc889fdecdf8243eba6fc8515f1)), refs [#720](https://github.com/Sycatle/senior-mode/issues/720)
* **check:** compact failure output, one line per finding ([02305e9](https://github.com/Sycatle/senior-mode/commit/02305e94273f8a816dfd40886bd088843f89255a)), refs [#478](https://github.com/Sycatle/senior-mode/issues/478)
* **check:** database, HTTP and file calls inside a loop ([2d0d052](https://github.com/Sycatle/senior-mode/commit/2d0d052853958a2ec3f3636f54749f5c617fa104)), refs [#757](https://github.com/Sycatle/senior-mode/issues/757)
* **check:** dead code and unused dependencies added by the diff ([8d75d35](https://github.com/Sycatle/senior-mode/commit/8d75d355167378f8609a248a6ab05de16f1b7224)), refs [#741](https://github.com/Sycatle/senior-mode/issues/741)
* **check:** detect commented-out code, outbound calls without a timeout and scattered env reads ([2a4f825](https://github.com/Sycatle/senior-mode/commit/2a4f825cfd9febac91c8b96afb3d3e18252fd8d9)), refs [#490](https://github.com/Sycatle/senior-mode/issues/490)
* **check:** detect swallowed errors, debug prints and TODO without issue on the diff ([52e13ee](https://github.com/Sycatle/senior-mode/commit/52e13ee897a3777eb328536bfca41ba8ec6f7214)), refs [#489](https://github.com/Sycatle/senior-mode/issues/489)
* **check:** duplication with the rule of three on the diff ([9acec08](https://github.com/Sycatle/senior-mode/commit/9acec084e628d358018cd0c19deb72f17b328306)), refs [#736](https://github.com/Sycatle/senior-mode/issues/736)
* **check:** foreign keys added without an index ([8794098](https://github.com/Sycatle/senior-mode/commit/87940982ff57dd1580e3903710e0132c653af6fa)), refs [#744](https://github.com/Sycatle/senior-mode/issues/744)
* **check:** hot paths of a spec need a benchmark ([ecbbd14](https://github.com/Sycatle/senior-mode/commit/ecbbd148403d18ec2b5b28724e2c82c0164daa73)), refs [#758](https://github.com/Sycatle/senior-mode/issues/758)
* **check:** import cycles closed by the diff ([6d38533](https://github.com/Sycatle/senior-mode/commit/6d38533f55c4af13a53358e3eb19bd5f914b1e0a)), refs [#742](https://github.com/Sycatle/senior-mode/issues/742)
* **check:** journeys declared in a spec, selected by the diff, each with its test ([8791219](https://github.com/Sycatle/senior-mode/commit/879121963099ba263102e97d34690703d8cb27d6)), refs [#795](https://github.com/Sycatle/senior-mode/issues/795)
* **check:** lint the migrations a diff adds or changes ([a3ba345](https://github.com/Sycatle/senior-mode/commit/a3ba345e71e42ed00da4f239828ab7678eb84a00)), refs [#747](https://github.com/Sycatle/senior-mode/issues/747)
* **check:** pre-push runs check --changed, audit and registry cached 24 h ([47e102d](https://github.com/Sycatle/senior-mode/commit/47e102d41b49c9018b9c957c8e86fbecd3978c81)), refs [#827](https://github.com/Sycatle/senior-mode/issues/827) [#824](https://github.com/Sycatle/senior-mode/issues/824)
* **check:** publish starts the tier 3 run detached and sets senior-mode/heavy ([f0ddbee](https://github.com/Sycatle/senior-mode/commit/f0ddbeecc9e403ec7659a49acc35672fb1ef6c9c)), refs [#717](https://github.com/Sycatle/senior-mode/issues/717)
* **check:** ratchet baseline for lint, coverage and architecture rules on legacy code ([5947728](https://github.com/Sycatle/senior-mode/commit/5947728b9a0ab7df395015ec305885473a74fbc6)), refs [#420](https://github.com/Sycatle/senior-mode/issues/420)
* **check:** selected journey tests run through the e2e command with one flaky rerun ([d832c91](https://github.com/Sycatle/senior-mode/commit/d832c91f49dae58fc5d4235b5a6f97432d4db039)), refs [#796](https://github.com/Sycatle/senior-mode/issues/796)
* **check:** suppressions need an issue and a reason, .only never passes ([5faaa81](https://github.com/Sycatle/senior-mode/commit/5faaa810f3e6972980f3bae4d710a2a239ea8a21)), refs [#722](https://github.com/Sycatle/senior-mode/issues/722)
* **check:** tier 3 compares hot-path benchmarks with the base ([f566006](https://github.com/Sycatle/senior-mode/commit/f5660060096088593ef3f13ef34fc0a7908c6b84)), refs [#761](https://github.com/Sycatle/senior-mode/issues/761)
* **cli:** senior-mode --version ([e294919](https://github.com/Sycatle/senior-mode/commit/e294919f3ed49132073f479f1a6eb63bfd1cfb56)), refs [#615](https://github.com/Sycatle/senior-mode/issues/615)
* **cli:** senior-mode demo --clean deletes only the repositories demo recorded ([50b1d6d](https://github.com/Sycatle/senior-mode/commit/50b1d6da8518e6739c21a7e1ac96ccef9fb96b88)), refs [#808](https://github.com/Sycatle/senior-mode/issues/808)
* **cli:** senior-mode demo creates a throwaway repository and delivers three toy tickets ([088c315](https://github.com/Sycatle/senior-mode/commit/088c315c513ce9761f697c8f657c668b76de4fec)), refs [#806](https://github.com/Sycatle/senior-mode/issues/806)
* **config:** autonomous defaults, fast profile shipped by default ([ad74c76](https://github.com/Sycatle/senior-mode/commit/ad74c76f14d0d932b651d746c275ca67856ed4a7))
* **config:** inherit config from the organization's .github repository ([1621607](https://github.com/Sycatle/senior-mode/commit/1621607d4e2754378c69875220bd559751601c75)), refs [#400](https://github.com/Sycatle/senior-mode/issues/400)
* **context:** a bounded repo map of symbols and signatures joins the briefing ([d47014c](https://github.com/Sycatle/senior-mode/commit/d47014c2605623c1053a04e11996626165405d74)), refs [#362](https://github.com/Sycatle/senior-mode/issues/362)
* **docs:** architecture prints and writes the generated map, check flags its drift ([1bf556d](https://github.com/Sycatle/senior-mode/commit/1bf556da33cef82a87d2e5dc7426882ce734508c))
* **doctor:** list every override, customization and lifted safety rule ([495f456](https://github.com/Sycatle/senior-mode/commit/495f45663daf229131d2ec92d8599ea45c09b68b)), refs [#446](https://github.com/Sycatle/senior-mode/issues/446)
* **doctor:** warn when the installed plugin lags its marketplace, and document the update ([7c236fa](https://github.com/Sycatle/senior-mode/commit/7c236fab2921d8ba4e2ce7c483613eddae233f69)), refs [#607](https://github.com/Sycatle/senior-mode/issues/607)
* **e2e:** axe accessibility checks in the journey E2E tests ([2d14689](https://github.com/Sycatle/senior-mode/commit/2d14689cc78fe736df86f97c3ab1b3783171b70e)), refs [#496](https://github.com/Sycatle/senior-mode/issues/496)
* **egress:** an allowlist proxy that refuses private addresses and logs refusals ([53930a3](https://github.com/Sycatle/senior-mode/commit/53930a364a66e2ba780541685d5da6763ad4b9e2)), refs [#780](https://github.com/Sycatle/senior-mode/issues/780)
* **evals:** skill and agent changes from a failure cause carry a before/after eval ([25830e8](https://github.com/Sycatle/senior-mode/commit/25830e809cf7519bde9c293ef3a208a0efd8d8f8)), refs [#368](https://github.com/Sycatle/senior-mode/issues/368)
* **frame:** framing creates epics under milestones that cite a goal ([4304c4a](https://github.com/Sycatle/senior-mode/commit/4304c4a1b2ddde9a5ef987027d883ba99a964b79)), refs [#361](https://github.com/Sycatle/senior-mode/issues/361)
* **hooks:** brief skill and a hook that refuses a delegation without its seven sections ([86841a5](https://github.com/Sycatle/senior-mode/commit/86841a536e382ba815cc092a5f096031f33bc861)), refs [#477](https://github.com/Sycatle/senior-mode/issues/477)
* **hooks:** brief-guard needs goal and verification only, proof reminds, frame from M ([12935b4](https://github.com/Sycatle/senior-mode/commit/12935b47f44c02972c12942315509d68b19c9f78)), refs [#830](https://github.com/Sycatle/senior-mode/issues/830) [#824](https://github.com/Sycatle/senior-mode/issues/824)
* **hooks:** tier 1 fixes the edited file after each edit ([6ab5659](https://github.com/Sycatle/senior-mode/commit/6ab565916c2f68d264ced88cdb6a9b1309d3699e)), refs [#482](https://github.com/Sycatle/senior-mode/issues/482)
* **lease:** an atomic lease on a git ref (claim, renew, takeover, release) for [#414](https://github.com/Sycatle/senior-mode/issues/414) ([aaa96e8](https://github.com/Sycatle/senior-mode/commit/aaa96e82d9421ed549355fa7e3058209cb0a2781))
* **presets:** a coverage command per preset feeds ratchet.patchCoverage ([a39e7bb](https://github.com/Sycatle/senior-mode/commit/a39e7bb2cae34e8ad696a58693ca6a1745e062e1)), refs [#494](https://github.com/Sycatle/senior-mode/issues/494)
* **presets:** node quality pack (strict typing, lint, a11y) and its adoption listing ([dff0217](https://github.com/Sycatle/senior-mode/commit/dff0217d0a5e555f6ef3ccfc320196aaa9a59e06)), refs [#728](https://github.com/Sycatle/senior-mode/issues/728)
* **presets:** python, go and rust quality packs ([a45be07](https://github.com/Sycatle/senior-mode/commit/a45be078f90599cf89d6c6fdf2f6376824e27c2c)), refs [#733](https://github.com/Sycatle/senior-mode/issues/733)
* **presets:** query-count helper per ORM and the N+1 assertion in journey tests ([734cea9](https://github.com/Sycatle/senior-mode/commit/734cea98fe72365005eadb70063d07830b59dc43)), refs [#499](https://github.com/Sycatle/senior-mode/issues/499)
* **ready:** a ticket whose paths sessions cannot write is labelled interactive, not Ready for an agent ([150c3d0](https://github.com/Sycatle/senior-mode/commit/150c3d07fc48da8fc2450ca4fcb89ccb0838e6b3)), refs [#822](https://github.com/Sycatle/senior-mode/issues/822)
* **ready:** agent S and M are Ready, delivery gates warn, pick takes specced L, refs of other repositories ([aba07e1](https://github.com/Sycatle/senior-mode/commit/aba07e1e87e666a38ef44d80d328621349ebf6f9)), refs [#828](https://github.com/Sycatle/senior-mode/issues/828) [#450](https://github.com/Sycatle/senior-mode/issues/450)
* **ready:** opt a human-filed milestone into Ready by rule under serve ([595ede3](https://github.com/Sycatle/senior-mode/commit/595ede38d3c7fbc683bb2d99455583abefdecbfe)), refs [#612](https://github.com/Sycatle/senior-mode/issues/612)
* **ready:** size budget weighs tests and docs less than code ([f71827c](https://github.com/Sycatle/senior-mode/commit/f71827c8d9606b1fb27339842cf3cb39338eb15c)), refs [#637](https://github.com/Sycatle/senior-mode/issues/637)
* **retro:** round trips, time in check, costliest checks and rework per agent ([ee623d0](https://github.com/Sycatle/senior-mode/commit/ee623d00e82bc69549747a5f77df3b4c52bb13e4)), refs [#486](https://github.com/Sycatle/senior-mode/issues/486)
* **retro:** the proof metrics of a long run (hourly snapshot, week report) ([ef3936e](https://github.com/Sycatle/senior-mode/commit/ef3936ec97c38da23dbf204b66ff76b95242d2bb)), refs [#423](https://github.com/Sycatle/senior-mode/issues/423)
* **review:** findings about senior-mode itself go upstream, not into the project ([744c6f6](https://github.com/Sycatle/senior-mode/commit/744c6f6ccbda509fda7ce366b84c39e10c626f5c)), refs [#678](https://github.com/Sycatle/senior-mode/issues/678)
* **review:** follow-up issues only for blocking or security findings, a pull request comment otherwise ([d4f9ea7](https://github.com/Sycatle/senior-mode/commit/d4f9ea72fdb58210a2fd7f184d6e71c2018eced7)), refs [#874](https://github.com/Sycatle/senior-mode/issues/874)
* **review:** performance review section ([32b1da3](https://github.com/Sycatle/senior-mode/commit/32b1da3115d6215275899be25dbd7b33fa8b65f7)), refs [#498](https://github.com/Sycatle/senior-mode/issues/498)
* **review:** reliability and compatibility sections, reuse and rule of three in the design axis ([0a26aec](https://github.com/Sycatle/senior-mode/commit/0a26aecfd94ed4c9ca6a68eadf12084a1cc34d23)), refs [#487](https://github.com/Sycatle/senior-mode/issues/487)
* **review:** senior-mode shots renders before and after screenshots and stores them ([8d0f2f9](https://github.com/Sycatle/senior-mode/commit/8d0f2f9e8838f474a89efbc0a047d35d797c3840)), refs [#792](https://github.com/Sycatle/senior-mode/issues/792)
* **review:** the preview URL of a UI pull request and its one comment ([16a9d7f](https://github.com/Sycatle/senior-mode/commit/16a9d7fd09b27634221fac4f347bbf5d21b16f06)), refs [#791](https://github.com/Sycatle/senior-mode/issues/791)
* **rules:** a new code rule warns for check.warnDays days before it blocks ([d84a7a1](https://github.com/Sycatle/senior-mode/commit/d84a7a1511e2b8a1b72c925b80ed203fe6108600)), refs [#872](https://github.com/Sycatle/senior-mode/issues/872)
* **run:** a verified plan before coding on M and L tickets ([8274b66](https://github.com/Sycatle/senior-mode/commit/8274b664aa71946e28a696fa55152df3512c393d)), refs [#352](https://github.com/Sycatle/senior-mode/issues/352)
* **run:** an unattended irreversible choice goes to the decision inbox ([cdefd55](https://github.com/Sycatle/senior-mode/commit/cdefd550ca612b132e43523e5ed5f65bedb45923)), refs [#363](https://github.com/Sycatle/senior-mode/issues/363)
* **run:** characterization tests before changing untested code ([1d8d001](https://github.com/Sycatle/senior-mode/commit/1d8d0019ba2525846558c46c153dc99f50a59109)), refs [#422](https://github.com/Sycatle/senior-mode/issues/422)
* **run:** sessions commit without a Claude co-author trailer, with a check ([7899a48](https://github.com/Sycatle/senior-mode/commit/7899a48df6a92f36bec02f6430c10a638129f8bc)), refs [#634](https://github.com/Sycatle/senior-mode/issues/634)
* **run:** sessions in proportion to the risk, the agent decides S and M questions ([52f8d8b](https://github.com/Sycatle/senior-mode/commit/52f8d8b37acbfbf991169a2533fc8716d45c37c7)), refs [#826](https://github.com/Sycatle/senior-mode/issues/826) [#824](https://github.com/Sycatle/senior-mode/issues/824)
* **run:** sessions read decisions and standing rules before stopping on a question ([de7db24](https://github.com/Sycatle/senior-mode/commit/de7db24fb927b9a4414e2e8aedb1ae648574f6d4)), refs [#679](https://github.com/Sycatle/senior-mode/issues/679)
* **sandbox:** sandbox.mode, runtime detection and the sandbox decision ([a3d7c0e](https://github.com/Sycatle/senior-mode/commit/a3d7c0e75ac57c5af4d4e4b65681ce263b2eeb6b)), refs [#760](https://github.com/Sycatle/senior-mode/issues/760)
* **sandbox:** sandbox.network, an internal network and the proxy variables for a session ([0ef7217](https://github.com/Sycatle/senior-mode/commit/0ef72172321210d009955f5a635382f1be6c981c)), refs [#783](https://github.com/Sycatle/senior-mode/issues/783)
* **sandbox:** the base image and the project's Dockerfile, built and tagged ([faf3606](https://github.com/Sycatle/senior-mode/commit/faf3606bdb9ca411607f8cf5095ff3e3adc64359)), refs [#763](https://github.com/Sycatle/senior-mode/issues/763)
* **serve:** a maintenance budget reserves a share of daemon capacity for gardening tickets ([8e30b32](https://github.com/Sycatle/senior-mode/commit/8e30b32e70821a4e7dc2701302f41ef8be609e8e)), refs [#351](https://github.com/Sycatle/senior-mode/issues/351)
* **serve:** a wrong red test goes back to the test-author instead of a person ([ba991b9](https://github.com/Sycatle/senior-mode/commit/ba991b990e3ae5adc0ec8c7778f5412b92bb5e15)), refs [#589](https://github.com/Sycatle/senior-mode/issues/589)
* **serve:** additive merge helper for shared root files (serve.sharedPaths) ([4c77d07](https://github.com/Sycatle/senior-mode/commit/4c77d07ae85928990263243d335ad3f4d58826f6)), refs [#716](https://github.com/Sycatle/senior-mode/issues/716)
* **serve:** assess a Dependabot pull request against the release age ([ed297b2](https://github.com/Sycatle/senior-mode/commit/ed297b22dfd2cee45eb5939725099cac8d4d9409)), refs [#721](https://github.com/Sycatle/senior-mode/issues/721)
* **serve:** best-of-N sessions for tickets that already failed once ([63cb555](https://github.com/Sycatle/senior-mode/commit/63cb555d5857f7c5dde6ce165437a862f40a343e)), refs [#367](https://github.com/Sycatle/senior-mode/issues/367)
* **serve:** carry senior-mode/ci over a rebase when the tree is identical ([29389a9](https://github.com/Sycatle/senior-mode/commit/29389a9f0a5152dd702a41bee319ec4c982fb4f9)), refs [#412](https://github.com/Sycatle/senior-mode/issues/412)
* **serve:** frame raw Backlog ideas into Ready tickets ([2dbf8af](https://github.com/Sycatle/senior-mode/commit/2dbf8af6f63756130f29754c7d44e2be6f1bfed9)), refs [#585](https://github.com/Sycatle/senior-mode/issues/585)
* **serve:** freeze the plugin version in a snapshot per run ([4b81960](https://github.com/Sycatle/senior-mode/commit/4b819600222ff32a8b3f6c550d90345d63e482f8)), refs [#782](https://github.com/Sycatle/senior-mode/issues/782)
* **serve:** hold the launches when sandbox.mode required cannot be met, note the host fallback once a day ([7fb3d6a](https://github.com/Sycatle/senior-mode/commit/7fb3d6a0bf2ceab84a2c81dcb5f09d4ddb88f5ac)), refs [#760](https://github.com/Sycatle/senior-mode/issues/760)
* **serve:** reload the config of the default branch at each poll, without a restart ([10a07c1](https://github.com/Sycatle/senior-mode/commit/10a07c1f1c99ccee0f570d77257c0969c0b8e8bb)), refs [#681](https://github.com/Sycatle/senior-mode/issues/681)
* **serve:** serve files a gardening ticket when docs/architecture.md drifts ([bd697ce](https://github.com/Sycatle/senior-mode/commit/bd697ce33e0afc3731f12a814e2789596b2edd1e)), refs [#347](https://github.com/Sycatle/senior-mode/issues/347)
* **serve:** session checkpoints in the draft pull request ([d8f27d6](https://github.com/Sycatle/senior-mode/commit/d8f27d6f1d3786157ac848ae342309e6a92b4151)), refs [#346](https://github.com/Sycatle/senior-mode/issues/346)
* **serve:** stale knowledge notes become gardening tickets ([b78fc03](https://github.com/Sycatle/senior-mode/commit/b78fc032a8fe0102af746291187ef808c4b28b04)), refs [#357](https://github.com/Sycatle/senior-mode/issues/357)
* **serve:** the daemon refuses orphan tickets ([c46e184](https://github.com/Sycatle/senior-mode/commit/c46e1843842d222bb737441d03269919929701d5)), refs [#358](https://github.com/Sycatle/senior-mode/issues/358)
* **serve:** timeout per Size, stall needs no output and no file change, breaker 3, no ticket limit by default ([ab8abd3](https://github.com/Sycatle/senior-mode/commit/ab8abd39514954fdc84a29914657f73f16a1149b)), refs [#829](https://github.com/Sycatle/senior-mode/issues/829)
* **setup:** a Dockerfile stub from the preset and the recorded sandbox mode ([51f7181](https://github.com/Sycatle/senior-mode/commit/51f7181ff8619407a29cbb2e31d347ee5bbdaa04)), refs [#785](https://github.com/Sycatle/senior-mode/issues/785)
* **setup:** architecture survey on adoption, validated by the owner ([dc1465e](https://github.com/Sycatle/senior-mode/commit/dc1465eb49d24ac1bbd7899306c18ce38eaccdd4)), refs [#419](https://github.com/Sycatle/senior-mode/issues/419)
* **setup:** attach a repository to an existing product Project ([0d8b62a](https://github.com/Sycatle/senior-mode/commit/0d8b62acfb9e7651fb1c1200f1091fc7ab6fecd8)), refs [#398](https://github.com/Sycatle/senior-mode/issues/398)
* **setup:** dependency freshness, minor and patch updates grouped, majors as tickets ([f8d1695](https://github.com/Sycatle/senior-mode/commit/f8d16957556c1f0c672306262a8dc2fe96979cd2)), refs [#497](https://github.com/Sycatle/senior-mode/issues/497)
* **setup:** move a repository's items to a shared Project with --move-items ([c065910](https://github.com/Sycatle/senior-mode/commit/c065910798b61afd9ae3d2c0a5000fe2efed8b62)), refs [#723](https://github.com/Sycatle/senior-mode/issues/723)
* **setup:** org template Project and organization ruleset printout ([811390e](https://github.com/Sycatle/senior-mode/commit/811390eb1afac595847b87129feeac1105c056fc)), refs [#401](https://github.com/Sycatle/senior-mode/issues/401)
* **setup:** protect .claude/senior-mode/** by default, existing lists extended ([b418881](https://github.com/Sycatle/senior-mode/commit/b418881a3fe958d8bc7bd67f38b4054fcafb6ae4)), refs [#739](https://github.com/Sycatle/senior-mode/issues/739)
* **setup:** protect the ratchet and architecture baselines in the presets' protected globs ([3268e47](https://github.com/Sycatle/senior-mode/commit/3268e475422abe0bda8ceee3638252fffeb41e8c)), refs [#703](https://github.com/Sycatle/senior-mode/issues/703)
* **setup:** record minVersion in .claude/senior-mode.json ([ef576dd](https://github.com/Sycatle/senior-mode/commit/ef576ddd5253c56e67f502ba905cdde549c61d1d)), refs [#666](https://github.com/Sycatle/senior-mode/issues/666)
* **setup:** setup repo --hooks, and a human fix when .git is read-only ([f4eec1f](https://github.com/Sycatle/senior-mode/commit/f4eec1fe1abc995cf56e67f9c8c28d3c7f7f2659)), refs [#608](https://github.com/Sycatle/senior-mode/issues/608)
* **setup:** setup repo --knowledge migrates an existing repository ([f297d1d](https://github.com/Sycatle/senior-mode/commit/f297d1d600821bd419c17b7bc723ece276faaf9f)), refs [#369](https://github.com/Sycatle/senior-mode/issues/369)
* **setup:** turn measured legacy debt into budgeted maintenance tickets ([e6a8634](https://github.com/Sycatle/senior-mode/commit/e6a8634e130b9dbc49d79d5017511970fe277534)), refs [#424](https://github.com/Sycatle/senior-mode/issues/424)
* **slot:** a slot.env template with per-slot ports and names ([a95330d](https://github.com/Sycatle/senior-mode/commit/a95330dbb54c619571d8617737d0b8d952752b1b)), refs [#755](https://github.com/Sycatle/senior-mode/issues/755)
* **slot:** slotDown and slotUp, and a slot.env stub from setup repo ([639b2ae](https://github.com/Sycatle/senior-mode/commit/639b2aec32cc8e695289281af1b5c740c45dbd40)), refs [#764](https://github.com/Sycatle/senior-mode/issues/764)
* **start:** preflight gh, push and declared tools before a session works ([bf31fae](https://github.com/Sycatle/senior-mode/commit/bf31faeaa968ebb3ccb0173659033731e8ac9a4d)), refs [#632](https://github.com/Sycatle/senior-mode/issues/632)
* **start:** start a ticket from a remote branch or an explicit base ([ed7a5c5](https://github.com/Sycatle/senior-mode/commit/ed7a5c5e3aa6c7ccfd77c570645c13c6b5c00c1b)), refs [#416](https://github.com/Sycatle/senior-mode/issues/416)
* **status:** journey hygiene, retro counts and the e2e command recorded by setup ([e7e5fb6](https://github.com/Sycatle/senior-mode/commit/e7e5fb69f10d446d5d6da6ff219113170f3cfb36)), refs [#798](https://github.com/Sycatle/senior-mode/issues/798)
* **status:** list needs-decision tickets with their question in the decision inbox ([5b0ec23](https://github.com/Sycatle/senior-mode/commit/5b0ec236fe9ff13d9dad1ab29a3c9468072b8c42)), refs [#621](https://github.com/Sycatle/senior-mode/issues/621)
* **status:** progress per level from vision goal to ticket ([bac05df](https://github.com/Sycatle/senior-mode/commit/bac05dff313e337c739a89a848c279330c9de03d)), refs [#353](https://github.com/Sycatle/senior-mode/issues/353)
* **status:** the sandbox line, runtime, network and the day's refusals and denials ([6fa0fe9](https://github.com/Sycatle/senior-mode/commit/6fa0fe9f5c6907cf5ccf086c77a991d39def452b)), refs [#786](https://github.com/Sycatle/senior-mode/issues/786)
* **tdd:** the test-author writes the E2E test of each journey a spec names, red first ([8d47505](https://github.com/Sycatle/senior-mode/commit/8d47505e74be39fc035d28aa10f9cbc3147971ef)), refs [#464](https://github.com/Sycatle/senior-mode/issues/464)
* **ui:** ui.paths, ui_pr and the prediction of a UI ticket ([a6070d1](https://github.com/Sycatle/senior-mode/commit/a6070d1400c3d0c3952dc28cbe59f69c70e6c168)), refs [#790](https://github.com/Sycatle/senior-mode/issues/790)


### Bug Fixes

* **board:** agent-filed tickets get Paths, or they run alone and stall parallelism ([3b03d95](https://github.com/Sycatle/senior-mode/commit/3b03d95c54defd42abc5f64ca038605067481dbc)), refs [#677](https://github.com/Sycatle/senior-mode/issues/677)
* **board:** issue create --parent past 100 sub-issues links the parent in the body ([9806c53](https://github.com/Sycatle/senior-mode/commit/9806c53a6f39ddb95b1ce16f58e5946e67cc2557)), refs [#614](https://github.com/Sycatle/senior-mode/issues/614)
* **board:** item set stops on an unknown field or option ([12c9cfe](https://github.com/Sycatle/senior-mode/commit/12c9cfe8b78f48b384dc60c0436d9fdf72cccd9a)), refs [#560](https://github.com/Sycatle/senior-mode/issues/560)
* **board:** large Project pages and boards go to jq through stdin, not as arguments ([d153201](https://github.com/Sycatle/senior-mode/commit/d153201affb416cdee9e64bbd89a16137ff63cc3)), refs [#583](https://github.com/Sycatle/senior-mode/issues/583)
* **board:** open issues missing from the Project are added to Backlog ([3cba95a](https://github.com/Sycatle/senior-mode/commit/3cba95ac77ca1e8035d1d3153c4f56ab04955e5b)), refs [#687](https://github.com/Sycatle/senior-mode/issues/687)
* **board:** read the Status back after writing it, and doctor checks the Project workflows ([236e57b](https://github.com/Sycatle/senior-mode/commit/236e57b80f6d907595dd220c592ed0fb971c464a)), refs [#633](https://github.com/Sycatle/senior-mode/issues/633)
* **check:** common is always part of the rule packs, merged with the quality packs of the presets ([62b1d45](https://github.com/Sycatle/senior-mode/commit/62b1d45ab7095c1d4433c04c02084501ee86743b))
* **check:** no secret finding for a port as password, and a stable allowlist hash ([a2dd8e0](https://github.com/Sycatle/senior-mode/commit/a2dd8e02e4e4cc216d408d2c401f2d39f7c0acbf)), refs [#641](https://github.com/Sycatle/senior-mode/issues/641)
* **check:** test-secret-scan.sh reads the compact failure lines ([ce08bc3](https://github.com/Sycatle/senior-mode/commit/ce08bc3980743dfb9c356c40aa3e09651bd6a6cb)), refs [#836](https://github.com/Sycatle/senior-mode/issues/836)
* **check:** tiers cases of test-check.sh no longer depend on pnpm being installed ([20a373e](https://github.com/Sycatle/senior-mode/commit/20a373e6cfa538e5539af498d9c342ab30c96ab2)), refs [#698](https://github.com/Sycatle/senior-mode/issues/698)
* **config:** setup answers and doctor follow the fast default, run tests cover maxTickets 0 ([1df0989](https://github.com/Sycatle/senior-mode/commit/1df09892d8a2789e3be4d2c53f1a18005649dcf4)), refs [#854](https://github.com/Sycatle/senior-mode/issues/854)
* **context:** read criteria under the same headings as ready ([94dfc8f](https://github.com/Sycatle/senior-mode/commit/94dfc8f059b1025eb290b8aad4e514c95045c62d)), refs [#756](https://github.com/Sycatle/senior-mode/issues/756)
* **doctor:** check the permissions of a fine-grained token and list the ones to grant ([10925a4](https://github.com/Sycatle/senior-mode/commit/10925a475e03fcbc521bef1500db00d9def9dff4)), refs [#613](https://github.com/Sycatle/senior-mode/issues/613)
* **doctor:** report a config written by a newer version as a version mismatch ([29436bc](https://github.com/Sycatle/senior-mode/commit/29436bcd169d85c2ed379f2ab3ca05e5a8c82c8f)), refs [#606](https://github.com/Sycatle/senior-mode/issues/606)
* **doctor:** tell a Claude Code sandbox from a logged-out gh or a missing claude ([6c1445b](https://github.com/Sycatle/senior-mode/commit/6c1445b4d016771d6d07fadce1f286cbd708925e)), refs [#605](https://github.com/Sycatle/senior-mode/issues/605)
* **frame:** decisions log merges without conflicts, and frame decide names its branch ([a293f05](https://github.com/Sycatle/senior-mode/commit/a293f05492a117101f8b313d9194d898ec296e5e)), refs [#639](https://github.com/Sycatle/senior-mode/issues/639)
* **frame:** frame decide comments the decision on its ticket ([50ab24b](https://github.com/Sycatle/senior-mode/commit/50ab24b403637aacf8d563552a3b9e1e37f67eb3)), refs [#673](https://github.com/Sycatle/senior-mode/issues/673)
* **guard:** reset rule reads its own target; lease force push allowed on an agent branch ([cd2d291](https://github.com/Sycatle/senior-mode/commit/cd2d291e2db4521d18aa172438e0fcffa6667ddd)), refs [#635](https://github.com/Sycatle/senior-mode/issues/635)
* **org:** an empty sha or etag in the org layer state no longer shifts checkedAt ([51843ad](https://github.com/Sycatle/senior-mode/commit/51843add0ca15751f1d7696f10edc10925f58a21)), refs [#900](https://github.com/Sycatle/senior-mode/issues/900)
* **pick:** never pick a Ready ticket labelled needs-human ([5248ba1](https://github.com/Sycatle/senior-mode/commit/5248ba12cb4122577985c599b3667f927dc50290)), refs [#603](https://github.com/Sycatle/senior-mode/issues/603)
* **ratchet:** match go coverage filenames to repo paths by stripping the module prefix ([86bfa7a](https://github.com/Sycatle/senior-mode/commit/86bfa7ae62a01181114fb03149e4f7fd5004c8d4)), refs [#856](https://github.com/Sycatle/senior-mode/issues/856)
* **ready:** always end with a summary of what was considered and why ([95069bb](https://github.com/Sycatle/senior-mode/commit/95069bbcec6d0f13b17ebc9e0d00aa901ad667e1)), refs [#610](https://github.com/Sycatle/senior-mode/issues/610)
* **ready:** find criteria under Criteria and Acceptance headings ([573afa2](https://github.com/Sycatle/senior-mode/commit/573afa28b32f8ab861d5a5c2c89a9e5c1d2c9c21)), refs [#611](https://github.com/Sycatle/senior-mode/issues/611)
* restore the pull requests that the merges of [#828](https://github.com/Sycatle/senior-mode/issues/828) and [#829](https://github.com/Sycatle/senior-mode/issues/829) reverted ([3723f22](https://github.com/Sycatle/senior-mode/commit/3723f22203c0f408233aa63d254ef3b8617e2eed))
* **review:** changes requested on a protected pull request set failure, not pending ([81a57c2](https://github.com/Sycatle/senior-mode/commit/81a57c2c1c48f2660cb3921f112012783496df99)), refs [#671](https://github.com/Sycatle/senior-mode/issues/671)
* **review:** follow-ups on unmerged code are blocked by the reviewed ticket ([cc1c63e](https://github.com/Sycatle/senior-mode/commit/cc1c63e9a312f26cf779e9888de0935b5709e473)), refs [#573](https://github.com/Sycatle/senior-mode/issues/573)
* **review:** the reviewer posts its verdict before its turn limit ([0036d91](https://github.com/Sycatle/senior-mode/commit/0036d91b684f58421b511d479b2361e4bfaff42a)), refs [#636](https://github.com/Sycatle/senior-mode/issues/636)
* **review:** the verdict names the sections applied again ([8bf002a](https://github.com/Sycatle/senior-mode/commit/8bf002ac14aeaef29ccb3f7e4ca93aade85f8b85)), refs [#905](https://github.com/Sycatle/senior-mode/issues/905)
* **run:** blocked and duplicate tickets are not outgrown and are not escalated ([eaa28ec](https://github.com/Sycatle/senior-mode/commit/eaa28ec360f31602c99ba06185a256911a75070f)), refs [#582](https://github.com/Sycatle/senior-mode/issues/582)
* **run:** the full check's output file is marked state-ok for state-writes ([412be27](https://github.com/Sycatle/senior-mode/commit/412be27cd44611e52060c5adbb56051394f6faf9))
* **serve:** a batch merge sets Done only the tickets its session delivered ([d75a8ed](https://github.com/Sycatle/senior-mode/commit/d75a8ed444031629517de68755f885dc5b6aed35)), refs [#574](https://github.com/Sycatle/senior-mode/issues/574)
* **serve:** a failed or narrowed batch leaves no ticket in progress or in review without a branch or pull request ([b8e8e87](https://github.com/Sycatle/senior-mode/commit/b8e8e87f7cc5df8bec53c3f8d2f8642e6b2c92c3)), refs [#820](https://github.com/Sycatle/senior-mode/issues/820)
* **serve:** a mechanical gap of ready gets fix rounds before needs-human ([bb41e29](https://github.com/Sycatle/senior-mode/commit/bb41e2963fda9adee35f9d39227d6658d9f7b2bc)), refs [#817](https://github.com/Sycatle/senior-mode/issues/817)
* **serve:** a retried GraphQL call keeps its body, and the status line names the file it read when it finds no plugin ([bc4cfd2](https://github.com/Sycatle/senior-mode/commit/bc4cfd240372ce207a197ecfbda95fea5d895dcb)), refs [#823](https://github.com/Sycatle/senior-mode/issues/823)
* **serve:** a session that ends on an api error is a transient failure relaunched once, and a batch does not fail with it ([4365d3a](https://github.com/Sycatle/senior-mode/commit/4365d3a633de9d085fec6fb6321b2f9a49b1ac23)), refs [#819](https://github.com/Sycatle/senior-mode/issues/819)
* **serve:** a stop that waits for a person does not count for the circuit breaker ([48b22c1](https://github.com/Sycatle/senior-mode/commit/48b22c155ea57e5c4496142f210bc06211d9c476)), refs [#672](https://github.com/Sycatle/senior-mode/issues/672)
* **serve:** an environment failure holds only its ticket, and needs-human is never retried ([b329e6a](https://github.com/Sycatle/senior-mode/commit/b329e6ac5ba027d581e609bba5c0c42c5652f9ba)), refs [#630](https://github.com/Sycatle/senior-mode/issues/630)
* **serve:** check the default branch after each merge and hold when it is red ([c933363](https://github.com/Sycatle/senior-mode/commit/c93336333c59027059ef97b6c311eb37c68a5445)), refs [#683](https://github.com/Sycatle/senior-mode/issues/683)
* **serve:** escape the backticks of the person verdict in the session prompts ([fe3057b](https://github.com/Sycatle/senior-mode/commit/fe3057b6fb64f2cb8214e663c57ae8f4223f7e86)), refs [#672](https://github.com/Sycatle/senior-mode/issues/672)
* **serve:** find a ticket's pull request by Closes or Supersedes, not only its first branch ([e3c5455](https://github.com/Sycatle/senior-mode/commit/e3c54555cbf96580930b180274836a76d81c9d24)), refs [#675](https://github.com/Sycatle/senior-mode/issues/675)
* **serve:** install Go modules one by one like start does ([5e57f74](https://github.com/Sycatle/senior-mode/commit/5e57f741ca729bc5ddfa5df69c802a099e2d976c)), refs [#554](https://github.com/Sycatle/senior-mode/issues/554)
* **serve:** re-review a pull request left at approve-human-merge after the rules change ([ef09138](https://github.com/Sycatle/senior-mode/commit/ef091381c88eb0a8b419b11cc006935a9d8126c4)), refs [#674](https://github.com/Sycatle/senior-mode/issues/674)
* **serve:** serve closes an open pull request a trusted claimant supersedes ([a1690ca](https://github.com/Sycatle/senior-mode/commit/a1690ca06e4c4335f7ba8469f07f936a0e6b39f9)), refs [#821](https://github.com/Sycatle/senior-mode/issues/821)
* **serve:** serve rebases a branch over a sandbox read-only file itself ([9399464](https://github.com/Sycatle/senior-mode/commit/9399464f8a60da9db4e94f95ea0d056bd42c41a4)), refs [#818](https://github.com/Sycatle/senior-mode/issues/818)
* **serve:** the default of hierarchy.exempt lives in the program, not in DEFAULTS ([c58fb9c](https://github.com/Sycatle/senior-mode/commit/c58fb9c0522a71cad10db5c8be8161c89fad781a)), refs [#358](https://github.com/Sycatle/senior-mode/issues/358)
* **serve:** the rebase output serve keeps under the serve dir is marked state-ok ([292436d](https://github.com/Sycatle/senior-mode/commit/292436d7cb6bf4fb119845c2879deed03c16d460)), refs [#905](https://github.com/Sycatle/senior-mode/issues/905)
* **setup:** accept setup github --dry-run on its own ([8cde79b](https://github.com/Sycatle/senior-mode/commit/8cde79bae3abe1d61d60b5690f882a3599d6045c)), refs [#596](https://github.com/Sycatle/senior-mode/issues/596)
* **setup:** create the type:* labels on an organization too ([5a963b0](https://github.com/Sycatle/senior-mode/commit/5a963b0b4b653d5ac20ccabafbe1c6ffc4d98c08)), refs [#604](https://github.com/Sycatle/senior-mode/issues/604)
* **setup:** detect the test command, and doctor flags tests no check runs ([591eb7f](https://github.com/Sycatle/senior-mode/commit/591eb7f902c477af0ddf6a301e548c501d231164)), refs [#638](https://github.com/Sycatle/senior-mode/issues/638)
* **setup:** never read the body of a failed protection call as required checks ([8e3af0d](https://github.com/Sycatle/senior-mode/commit/8e3af0da73988bb07104e0e2c3ebaae642a2b542)), refs [#595](https://github.com/Sycatle/senior-mode/issues/595)
* **setup:** record no convention inferred from fewer than five pull requests ([3e7faf5](https://github.com/Sycatle/senior-mode/commit/3e7faf5d1cbf0c2e40a2229693e88931ea5f9a72)), refs [#609](https://github.com/Sycatle/senior-mode/issues/609)
* **status:** pass the large documents of the report to jq through files, not the argument list ([2b878f8](https://github.com/Sycatle/senior-mode/commit/2b878f86f02f56adf44abdaee9f79542f9944371)), refs [#877](https://github.com/Sycatle/senior-mode/issues/877)
* **tdd:** a red-test list binds its own ticket's branch and a stacked branch's list is computed against its parent ([07bbf5d](https://github.com/Sycatle/senior-mode/commit/07bbf5d86485559c7dee7e32fc36972467d2daba)), refs [#875](https://github.com/Sycatle/senior-mode/issues/875)
* **tests:** serve AG busy session tolerates a late start under load ([#579](https://github.com/Sycatle/senior-mode/issues/579)) ([ab700ff](https://github.com/Sycatle/senior-mode/commit/ab700ffceda18f52f90a3d161f04351f962b567e))
* **tests:** serve G and run T wait on events, not wall-clock budgets ([#579](https://github.com/Sycatle/senior-mode/issues/579)) ([3619b18](https://github.com/Sycatle/senior-mode/commit/3619b18b6025238f75d03efbddb87733b225ebac))
* **tests:** silence SC2016 on the literal pattern of test-timing-cases ([#579](https://github.com/Sycatle/senior-mode/issues/579)) ([cf2200c](https://github.com/Sycatle/senior-mode/commit/cf2200c61ea7ed24b97fe9f289488343cbc0938f))
* **tests:** test-architecture passes shellcheck ([881200c](https://github.com/Sycatle/senior-mode/commit/881200cb91615cbe627363f383772dee2d5f1ac2))
* **tests:** test-serve PK and BS write their config outside XDG_CONFIG_HOME ([851a227](https://github.com/Sycatle/senior-mode/commit/851a22777c907ecfcc2adf4fb24e0eac748234b5)), refs [#849](https://github.com/Sycatle/senior-mode/issues/849)
* **tests:** the --watch case of test-status waits on redraws, not on a wall-clock timeout ([1d26ff0](https://github.com/Sycatle/senior-mode/commit/1d26ff0e8fbd7caa6a42c8da901a79e97af42b40)), refs [#645](https://github.com/Sycatle/senior-mode/issues/645)
* **test:** the chaos sweep ignores the demo fault point, which is not on the serve path ([996f610](https://github.com/Sycatle/senior-mode/commit/996f61022f06d1f40eb857698da3c4da120a728a))


### Performance Improvements

* **check:** pre-push reuses a green check of the same tree and runs only the checks the diff affects ([feb4dfe](https://github.com/Sycatle/senior-mode/commit/feb4dfe31afd75ba076b4d6f45fdc81d1e17b926)), refs [#876](https://github.com/Sycatle/senior-mode/issues/876)

## [0.8.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.7.0...senior-mode--v0.8.0) (2026-11-25)


### Features

* **check:** architecture rules from the config fail the check, with a ratchet baseline ([cf45f42](https://github.com/Sycatle/senior-mode/commit/cf45f42b4246378a9ea9e5cf80c330f99f94e703)), refs [#337](https://github.com/Sycatle/senior-mode/issues/337)
* **check:** check --changed runs what the diff impacts ([92fdce9](https://github.com/Sycatle/senior-mode/commit/92fdce98b9a3cf34539718c36cbda884c9c3b386)), refs [#339](https://github.com/Sycatle/senior-mode/issues/339)
* **check:** knowledge notes have a validated format ([afc427a](https://github.com/Sycatle/senior-mode/commit/afc427ab5376ddd35e48e879f1069afca1b1ad3e)), refs [#333](https://github.com/Sycatle/senior-mode/issues/333)
* **check:** notes citing missing paths are flagged ([55b14ad](https://github.com/Sycatle/senior-mode/commit/55b14adce5a3cc0d91f4fa4865a2f32660451272)), refs [#345](https://github.com/Sycatle/senior-mode/issues/345)
* **check:** run only the packages a diff affects ([6688c75](https://github.com/Sycatle/senior-mode/commit/6688c75a2b63c28763979d9ebea8daf84c4b4b19)), refs [#418](https://github.com/Sycatle/senior-mode/issues/418)
* **cli:** hotfix lane for production emergencies ([b82e54e](https://github.com/Sycatle/senior-mode/commit/b82e54e3a49d3cf1f48d60a5e42e649e178e7ed9)), refs [#322](https://github.com/Sycatle/senior-mode/issues/322)
* **context:** the briefing fits a token budget, goes from stable to variable and shows each note's age ([8917248](https://github.com/Sycatle/senior-mode/commit/891724856cd6708ccc67f59c4bca059cedcbbb30)), refs [#343](https://github.com/Sycatle/senior-mode/issues/343)
* **context:** the briefing lists related tickets and framing decisions and works without GitHub ([2a9a24a](https://github.com/Sycatle/senior-mode/commit/2a9a24ae121fd8b004c35f8a1ce665c64129c68c)), refs [#354](https://github.com/Sycatle/senior-mode/issues/354)
* **context:** the briefing selects and ranks the specs, ADRs and notes that govern the ticket's Paths ([4251f04](https://github.com/Sycatle/senior-mode/commit/4251f04418b0c9490d62ee3ccf379dadfb6f198e)), refs [#338](https://github.com/Sycatle/senior-mode/issues/338)
* **context:** the briefing shows the history of the ticket's Paths ([a450b25](https://github.com/Sycatle/senior-mode/commit/a450b259e45cc773ba8478465b2e3ddf656fc02c)), refs [#349](https://github.com/Sycatle/senior-mode/issues/349)
* **frame:** acceptance criteria become red test skeletons ([5c77eb6](https://github.com/Sycatle/senior-mode/commit/5c77eb6ed8523f14aeba0cc52794e43caa8a20bc)), refs [#311](https://github.com/Sycatle/senior-mode/issues/311)
* **notify:** a daily digest of what the daemon did ([de202db](https://github.com/Sycatle/senior-mode/commit/de202db45d9f0e54c9a772a98a685f013ef0ec8e)), refs [#309](https://github.com/Sycatle/senior-mode/issues/309)
* **presets:** record the packages of a monorepo in setup repo ([a09c34e](https://github.com/Sycatle/senior-mode/commit/a09c34e3efc2bb2be83730fb9848b6321aba9b02)), refs [#323](https://github.com/Sycatle/senior-mode/issues/323)
* **retro:** a failure taxonomy opens a targeted improvement ticket when a cause repeats ([8376e6c](https://github.com/Sycatle/senior-mode/commit/8376e6cf8c8dada72236d744cc77bb8dabb9abdb)), refs [#364](https://github.com/Sycatle/senior-mode/issues/364)
* **retro:** retro proposes merging and deleting notes and promotes or drops agent memory drafts ([92d8dd7](https://github.com/Sycatle/senior-mode/commit/92d8dd71054d93fc6f9fc40702192a0ba58f461d)), refs [#340](https://github.com/Sycatle/senior-mode/issues/340)
* **review:** the reviewer promotes a finding seen twice into a knowledge note ([fb273f8](https://github.com/Sycatle/senior-mode/commit/fb273f839da389974dd1ffe395efeccc08b91a50)), refs [#359](https://github.com/Sycatle/senior-mode/issues/359)
* **serve:** reconcile sessions, merged pull requests and a hung gh after a crash ([29ea85c](https://github.com/Sycatle/senior-mode/commit/29ea85c6ced9f1280f1fdd9c2c207b048daa1a5f)), refs [#379](https://github.com/Sycatle/senior-mode/issues/379)
* **serve:** watchdog for hung sessions, orphans and stale locks ([c762805](https://github.com/Sycatle/senior-mode/commit/c7628053420cd795cfc280b2d8ac6dd8ee68643b)), refs [#384](https://github.com/Sycatle/senior-mode/issues/384)
* **serve:** write every state file whole, under one lock ([e96087d](https://github.com/Sycatle/senior-mode/commit/e96087d00eb8254ad588124354dc5cd54d8e1dab)), refs [#381](https://github.com/Sycatle/senior-mode/issues/381)
* **setup:** opt out of hosted preview deployments ([d1d7bd0](https://github.com/Sycatle/senior-mode/commit/d1d7bd0bd32cd2736b67b3bc8177fda6907b5513)), refs [#542](https://github.com/Sycatle/senior-mode/issues/542)
* **setup:** setup proposes the stack's language server ([fcbcb66](https://github.com/Sycatle/senior-mode/commit/fcbcb669c06a79d9950803b34360090d534577a5)), refs [#341](https://github.com/Sycatle/senior-mode/issues/341)
* **status:** a decision inbox groups everything waiting for the human ([4d56a94](https://github.com/Sycatle/senior-mode/commit/4d56a945843395d9748236d3e58e863f4d64f3ef)), refs [#308](https://github.com/Sycatle/senior-mode/issues/308)
* **tdd:** the implementer adds a knowledge note when it hits a pitfall ([d71f8c0](https://github.com/Sycatle/senior-mode/commit/d71f8c0e42b35237bc626ec6b092a572f2a29258)), refs [#336](https://github.com/Sycatle/senior-mode/issues/336)


### Bug Fixes

* **board:** read a Todo status as Backlog ([838ac4a](https://github.com/Sycatle/senior-mode/commit/838ac4aa997fab0e7d71c851358191e4ff087f22)), refs [#556](https://github.com/Sycatle/senior-mode/issues/556)
* **board:** read the board when check runs are forbidden to the token ([2d68121](https://github.com/Sycatle/senior-mode/commit/2d6812156279b465789c4c6a63d322a6f4c5cf66)), refs [#548](https://github.com/Sycatle/senior-mode/issues/548)
* **red-tests:** verify without a git worktree, and not after a test-author record ([830cb21](https://github.com/Sycatle/senior-mode/commit/830cb21f8f7af0744704524140264a345fdfa1f7)), refs [#563](https://github.com/Sycatle/senior-mode/issues/563)
* **serve:** align the failure classification with spec 373 section 1 ([470e013](https://github.com/Sycatle/senior-mode/commit/470e01361c432aa8ec601c068b387f87b3a16e76)), refs [#432](https://github.com/Sycatle/senior-mode/issues/432)
* **serve:** an unknown environment failure does not relaunch the same ticket in a loop ([f6607d5](https://github.com/Sycatle/senior-mode/commit/f6607d58fce9f74c336cd898de55e3aa8965a727)), refs [#569](https://github.com/Sycatle/senior-mode/issues/569)

## [0.7.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.6.0...senior-mode--v0.7.0) (2026-11-24)


### Features

* **adr:** paths in the ADR template, derived or asked ([2826b78](https://github.com/Sycatle/senior-mode/commit/2826b789613e511d1e6b9d3fa8750b01ba7881e5)), refs [#335](https://github.com/Sycatle/senior-mode/issues/335)
* **check:** context hygiene for CLAUDE.md, skills and ADR paths ([c329a28](https://github.com/Sycatle/senior-mode/commit/c329a28dfa9f2ac55794c411a9f5d18da41f5c60)), refs [#314](https://github.com/Sycatle/senior-mode/issues/314)
* **merge:** local protection so serve merges on GitHub Free, with a push audit ([483278a](https://github.com/Sycatle/senior-mode/commit/483278a8c9c60eecd7c8b8261e56d7ba3f5ef09d)), refs [#523](https://github.com/Sycatle/senior-mode/issues/523)
* **review:** the reviewer runs on a different model than the implementer by default ([0b90c7a](https://github.com/Sycatle/senior-mode/commit/0b90c7a23ef8ab46b18f80656a133cf8f0bcb13a)), refs [#304](https://github.com/Sycatle/senior-mode/issues/304)
* **serve:** added tests must fail without the change, and assertion-free tests are refused ([bb853bb](https://github.com/Sycatle/senior-mode/commit/bb853bb288e8bc97a3eb8c817b1b153b5b42c3c4)), refs [#306](https://github.com/Sycatle/senior-mode/issues/306)


### Bug Fixes

* **run:** no --strict-mcp-config under a managed MCP config; schema accepts cached Iteration and date fields ([b9646a1](https://github.com/Sycatle/senior-mode/commit/b9646a134084822d1c386bfc1a3c32736c573d77)), refs [#540](https://github.com/Sycatle/senior-mode/issues/540)
* **setup:** fresh Project without Iteration, workflows unreadable with nothing to disable ([33e396f](https://github.com/Sycatle/senior-mode/commit/33e396fe7599261fbb06f448f5c5b754cce46ddf)), refs [#536](https://github.com/Sycatle/senior-mode/issues/536)

## [0.6.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.5.0...senior-mode--v0.6.0) (2026-11-24)


### Features

* **check:** keep the full log of a failed check and print its path ([4359e09](https://github.com/Sycatle/senior-mode/commit/4359e0938e25047f9224c3396e434f99db1c4fe9)), refs [#294](https://github.com/Sycatle/senior-mode/issues/294)
* **check:** look up the dependencies a branch adds on their registries ([5a1b3cf](https://github.com/Sycatle/senior-mode/commit/5a1b3cfbc757056a145fcd9f9eda3a6e8cb5fed0)), refs [#302](https://github.com/Sycatle/senior-mode/issues/302)
* **check:** report added check suppressions ([0b5acfa](https://github.com/Sycatle/senior-mode/commit/0b5acfa040adf5196e4d67891bf4db87d72394f3)), refs [#437](https://github.com/Sycatle/senior-mode/issues/437)
* **check:** reuse the project's CI with ci.mode existing ([a973f3e](https://github.com/Sycatle/senior-mode/commit/a973f3edcf39adc6fa9c76277cc7a0ea3896084e)), refs [#417](https://github.com/Sycatle/senior-mode/issues/417)
* **cli:** never pick or merge what comes from outside the team ([19f7ad4](https://github.com/Sycatle/senior-mode/commit/19f7ad4e57b0431c4bfb5519430da151f1ece101))
* **config:** layers, overrides and process profiles ([b3ee9f3](https://github.com/Sycatle/senior-mode/commit/b3ee9f3878d3676263a2526cbd70a550aae08800)), refs [#307](https://github.com/Sycatle/senior-mode/issues/307)
* **config:** validate the configuration and publish its JSON schema ([f3db043](https://github.com/Sycatle/senior-mode/commit/f3db043e5bf04e84eff54fbcb0d5b4d3be250695)), refs [#317](https://github.com/Sycatle/senior-mode/issues/317)
* **doctor:** diagnose the installation and summarize the customization ([cb80f28](https://github.com/Sycatle/senior-mode/commit/cb80f28584ffb611b9532eb542f9f4a492f70340)), refs [#316](https://github.com/Sycatle/senior-mode/issues/316)
* **frame:** docs/vision.md holds goals and non-goals and framing consults it ([1b91a39](https://github.com/Sycatle/senior-mode/commit/1b91a394b9994b3d2368bb3a3d1206a02e79f533)), refs [#342](https://github.com/Sycatle/senior-mode/issues/342)
* **frame:** log framing answers in a dated decision log ([76977fc](https://github.com/Sycatle/senior-mode/commit/76977fc863fb5ff8404e7ddeeceee5262064c644)), refs [#310](https://github.com/Sycatle/senior-mode/issues/310)
* **frame:** size and frame a plain request without a command ([f923880](https://github.com/Sycatle/senior-mode/commit/f923880e9a0e2a1da0e3adfdc87b273249041712)), refs [#517](https://github.com/Sycatle/senior-mode/issues/517)
* **frame:** spike tickets are timeboxed research that produce a note ([2e0d0cd](https://github.com/Sycatle/senior-mode/commit/2e0d0cda90f1769720e71c9d70e722618194e461)), refs [#321](https://github.com/Sycatle/senior-mode/issues/321)
* **guard:** cover more credential files and credentialed git URLs ([7044cdb](https://github.com/Sycatle/senior-mode/commit/7044cdb76ef7806736c3cce27b29e30ec7be38c7)), refs [#434](https://github.com/Sycatle/senior-mode/issues/434)
* **guard:** deny reading business and production data, like secrets ([ef87b4d](https://github.com/Sycatle/senior-mode/commit/ef87b4d02c179569e1e2aa28bc20c7fbbb03fe40)), refs [#433](https://github.com/Sycatle/senior-mode/issues/433)
* **guard:** deny sending local files and content to third-party endpoints ([1f6296b](https://github.com/Sycatle/senior-mode/commit/1f6296bf56496227212e1fe9567d6bfd39dfbf54)), refs [#435](https://github.com/Sycatle/senior-mode/issues/435)
* **notify:** webhook from SENIOR_MODE_NOTIFY_WEBHOOK, out of the tracked config ([1ddb5c4](https://github.com/Sycatle/senior-mode/commit/1ddb5c4cd48cec01b0fd0787a2f5b2bbc3df01f4)), refs [#522](https://github.com/Sycatle/senior-mode/issues/522)
* **ready:** a pull request bigger than its ticket's size budget is not ready ([bdb4969](https://github.com/Sycatle/senior-mode/commit/bdb4969fe2f5cd1a449962a177e683ab543d0410)), refs [#303](https://github.com/Sycatle/senior-mode/issues/303)
* **ready:** a pull request closing several tickets needs one commit per ticket ([1811122](https://github.com/Sycatle/senior-mode/commit/1811122c6e0b85b9f00ca30ddc86bfc50a6946f7)), refs [#297](https://github.com/Sycatle/senior-mode/issues/297)
* **ready:** self-review of the diff with evidence per acceptance criterion ([41db2ee](https://github.com/Sycatle/senior-mode/commit/41db2eeaa2cf1c4baf1544555eb25b8d0f9cf414)), refs [#356](https://github.com/Sycatle/senior-mode/issues/356)
* **retro:** compare announced sizes with actual effort ([bb51e08](https://github.com/Sycatle/senior-mode/commit/bb51e081b1e42b3396a20aade0468f8621e59b3e)), refs [#313](https://github.com/Sycatle/senior-mode/issues/313)
* **retro:** token use and estimated USD per ticket and role ([7f431b4](https://github.com/Sycatle/senior-mode/commit/7f431b4984df1297f445fcd8bb47a2df957c960f)), refs [#299](https://github.com/Sycatle/senior-mode/issues/299)
* **review:** check hashing, cryptography, randomness, headers, CORS, scopes and errors ([b8f1fb0](https://github.com/Sycatle/senior-mode/commit/b8f1fb0c8d0386d2eecede84ed5265e342243673)), refs [#440](https://github.com/Sycatle/senior-mode/issues/440)
* **review:** treat a fork or non-collaborator pull request as untrusted data ([20b26f2](https://github.com/Sycatle/senior-mode/commit/20b26f2a22b3b8f5f8f9b2a673eda0b864953c57))
* **run:** follow the project's branch, base and merge method ([13fbd80](https://github.com/Sycatle/senior-mode/commit/13fbd80878151b081fc7e79a52ec0966a0ad9ea2)), refs [#415](https://github.com/Sycatle/senior-mode/issues/415)
* **serve:** classify session ends as transient, environment or ticket failures ([0b829fb](https://github.com/Sycatle/senior-mode/commit/0b829fb988c54505e8b8975abbad0178aaf8d9f1)), refs [#377](https://github.com/Sycatle/senior-mode/issues/377) [#334](https://github.com/Sycatle/senior-mode/issues/334)
* **setup:** detect the workflow of an existing project ([823d842](https://github.com/Sycatle/senior-mode/commit/823d842e38c4df49ba07befec6deeec3130dcd8b)), refs [#413](https://github.com/Sycatle/senior-mode/issues/413)
* **setup:** github.requiredChecks false keeps setup from adding required status checks ([e2bac0e](https://github.com/Sycatle/senior-mode/commit/e2bac0e2ae26f475e05ed3a010d8b194f50bb745)), refs [#296](https://github.com/Sycatle/senior-mode/issues/296)
* **setup:** setup asks three questions and detects the rest ([80be5d3](https://github.com/Sycatle/senior-mode/commit/80be5d3bac3294f6d7070f966ab1e159c6c4345c)), refs [#320](https://github.com/Sycatle/senior-mode/issues/320)
* **setup:** setup github --upgrade adds missing fields and options to an existing board ([098ddb1](https://github.com/Sycatle/senior-mode/commit/098ddb1769f12e4c645a4ed6cd38caea417c4dc0)), refs [#298](https://github.com/Sycatle/senior-mode/issues/298)
* **setup:** setup remove takes senior-mode out of a repository ([94d3256](https://github.com/Sycatle/senior-mode/commit/94d3256f73128d4a26d70baf88a04d22e26bcf70)), refs [#300](https://github.com/Sycatle/senior-mode/issues/300)
* **skills:** three verbs for the human - frame, go, status ([152269b](https://github.com/Sycatle/senior-mode/commit/152269bac8b4ec6b1d33642d0101cb3c09c045cf)), refs [#319](https://github.com/Sycatle/senior-mode/issues/319)
* **spec:** Security section filled by the architect and checked by review ([8b4dfe1](https://github.com/Sycatle/senior-mode/commit/8b4dfe1230b97d0fbfc970091518c6971d071b9d)), refs [#438](https://github.com/Sycatle/senior-mode/issues/438)
* **status:** find the pull request of a commit through GitHub for the spec drift ([aaf873e](https://github.com/Sycatle/senior-mode/commit/aaf873ee7badb71303e2bb26ccccb94bb55708de)), refs [#331](https://github.com/Sycatle/senior-mode/issues/331)
* **status:** report drift between accepted specs and the code ([bdce124](https://github.com/Sycatle/senior-mode/commit/bdce1249f8624941c12b5472769b3b40dbbb9854)), refs [#169](https://github.com/Sycatle/senior-mode/issues/169)
* **tdd:** abuse tests first for security-relevant code ([83cf300](https://github.com/Sycatle/senior-mode/commit/83cf3003988271dcca37e39c078ed752b33669fc)), refs [#439](https://github.com/Sycatle/senior-mode/issues/439)


### Bug Fixes

* **check:** give each concurrent check run its own temp and lock paths ([2e58022](https://github.com/Sycatle/senior-mode/commit/2e580221744d5f3f4eca4021505ee8a18c3b7828)), refs [#295](https://github.com/Sycatle/senior-mode/issues/295)
* **frame:** vision.maxLines is in the config schema ([1cb8979](https://github.com/Sycatle/senior-mode/commit/1cb89799a7a3fe0f39acbe43d82858820a715bc3)), refs [#342](https://github.com/Sycatle/senior-mode/issues/342)
* **run:** sessions see the project's settings only, in a trusted worktree ([2cbda8f](https://github.com/Sycatle/senior-mode/commit/2cbda8f989e8e1843626acfa24b284bfb26fce51)), refs [#348](https://github.com/Sycatle/senior-mode/issues/348) [#350](https://github.com/Sycatle/senior-mode/issues/350)
* **serve:** an integrator session holds back tickets whose Paths overlap its own ([4421239](https://github.com/Sycatle/senior-mode/commit/44212397a81c71bc3708d9f881ddc2633f25f7f7)), refs [#426](https://github.com/Sycatle/senior-mode/issues/426)
* **serve:** cap ticket starts per hour, not role sessions ([6ea993e](https://github.com/Sycatle/senior-mode/commit/6ea993eb6e03fc880efecb6218a99b052d5604b3)), refs [#355](https://github.com/Sycatle/senior-mode/issues/355)
* **serve:** compare the Paths of the board, not the config, before starting a ticket ([419ab89](https://github.com/Sycatle/senior-mode/commit/419ab89fad901c334c035b7e140f76ea57ab8066)), refs [#344](https://github.com/Sycatle/senior-mode/issues/344)
* **serve:** cut a gh or git call that does not answer, as a transient failure ([9ecca3d](https://github.com/Sycatle/senior-mode/commit/9ecca3d1639f67ea425b1473d8a9d400daf5268e)), refs [#382](https://github.com/Sycatle/senior-mode/issues/382)
* **serve:** give a batch session the serve prompt, which never sets senior-mode/review ([85c1fa3](https://github.com/Sycatle/senior-mode/commit/85c1fa33f330f8e3f45d9a99a85725a20ab9c489)), refs [#305](https://github.com/Sycatle/senior-mode/issues/305)
* **serve:** leave a ticket In review after its integrator supersedes the pull request ([6ac2e02](https://github.com/Sycatle/senior-mode/commit/6ac2e0219cf12bb2dc79888ead4b13c7cf4d6ea6)), refs [#285](https://github.com/Sycatle/senior-mode/issues/285)
* **setup:** say what to do when the board template is unreadable ([dc476af](https://github.com/Sycatle/senior-mode/commit/dc476afe53def74bb213d2be1f47c5df224f5ce8)), refs [#527](https://github.com/Sycatle/senior-mode/issues/527)

## [0.5.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.4.0...senior-mode--v0.5.0) (2026-11-23)


### Features

* **board:** publish health, archive Done items, iterations and dates ([4eb318d](https://github.com/Sycatle/senior-mode/commit/4eb318d8ae019ac6729cbeba2f7757afccdbe4f2)), refs [#177](https://github.com/Sycatle/senior-mode/issues/177) [#179](https://github.com/Sycatle/senior-mode/issues/179) [#180](https://github.com/Sycatle/senior-mode/issues/180)
* **setup:** create the board by copying the senior-mode template Project ([60b47fc](https://github.com/Sycatle/senior-mode/commit/60b47fc129ce10d2dbade51a88601561f75d187d)), refs [#176](https://github.com/Sycatle/senior-mode/issues/176)
* **setup:** migrate an existing board to a Project built from the template ([9696b7c](https://github.com/Sycatle/senior-mode/commit/9696b7c3944bafb8281c300d333af2eed057b0f9)), refs [#181](https://github.com/Sycatle/senior-mode/issues/181)
* **setup:** the Project README and description state the process ([ee4da28](https://github.com/Sycatle/senior-mode/commit/ee4da2810f884e07a4871ae822ec7d6be8088ed1)), refs [#178](https://github.com/Sycatle/senior-mode/issues/178)

## [0.4.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.3.0...senior-mode--v0.4.0) (2026-11-23)


### Features

* **run:** start a batch as one worktree, one session and one pull request ([217feb4](https://github.com/Sycatle/senior-mode/commit/217feb456ce9d0cf3a202e38fc3221b9dc19b9a2)), refs [#263](https://github.com/Sycatle/senior-mode/issues/263)
* **serve:** ready by rule each poll and recovery of orphaned tickets ([16e439e](https://github.com/Sycatle/senior-mode/commit/16e439eabd54eb14201bff2c71d521d022a7d15c)), refs [#272](https://github.com/Sycatle/senior-mode/issues/272)
* **serve:** recover every ticket of a lost batch session ([1520ce4](https://github.com/Sycatle/senior-mode/commit/1520ce4c2a96673b8b7f72713da322a1572968ad)), refs [#263](https://github.com/Sycatle/senior-mode/issues/263)
* **serve:** reviewer, test-author, fix-round and integrator sessions with native auto-merge ([f7e32ba](https://github.com/Sycatle/senior-mode/commit/f7e32baa3a0c20045493526a6e303a399900d8c6)), refs [#151](https://github.com/Sycatle/senior-mode/issues/151) [#173](https://github.com/Sycatle/senior-mode/issues/173)


### Bug Fixes

* **serve:** label a pull request that can never merge needs-human ([6268fa1](https://github.com/Sycatle/senior-mode/commit/6268fa1f591f74667dd1b0359179a69dcfad52ae)), refs [#282](https://github.com/Sycatle/senior-mode/issues/282)

## [0.3.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.2.0...senior-mode--v0.3.0) (2026-11-23)


### Features

* **agents:** a security agent on Opus for protected zones and L tickets ([051deba](https://github.com/Sycatle/senior-mode/commit/051deba9b095651296e7e7ca08ac6285d9662538)), refs [#141](https://github.com/Sycatle/senior-mode/issues/141)
* **board:** a Severity field and the security label ([09892b2](https://github.com/Sycatle/senior-mode/commit/09892b2462523d71e66d88005704c1cbb0bedbc2)), refs [#184](https://github.com/Sycatle/senior-mode/issues/184)
* **check:** audit the dependencies of the lockfile ([4cd5c23](https://github.com/Sycatle/senior-mode/commit/4cd5c23af21f048900810d8836046a5f226b7472)), refs [#142](https://github.com/Sycatle/senior-mode/issues/142)
* **check:** scan the added lines for secrets ([12a60ae](https://github.com/Sycatle/senior-mode/commit/12a60aedef3fd5c1a8bfea5db82e811f340af7da)), refs [#143](https://github.com/Sycatle/senior-mode/issues/143)
* **clean:** senior-mode clean removes merged worktrees, branches and stale run files ([0ac3323](https://github.com/Sycatle/senior-mode/commit/0ac332368a60176936b3def3fd7d059acb4e2957)), refs [#225](https://github.com/Sycatle/senior-mode/issues/225)
* **cli:** record the red tests of the test-author session ([cf40a00](https://github.com/Sycatle/senior-mode/commit/cf40a006171522f02e90de800a4574e22510f70c)), refs [#191](https://github.com/Sycatle/senior-mode/issues/191)
* **guard:** a ticket session cannot edit or delete the red tests of the test-author ([c56ae6f](https://github.com/Sycatle/senior-mode/commit/c56ae6fa5247a20094eebfd051d7a39211897afd)), refs [#191](https://github.com/Sycatle/senior-mode/issues/191)
* **guard:** only the reviewer role may post the senior-mode/review status ([a98c256](https://github.com/Sycatle/senior-mode/commit/a98c256974bfd321cc29c16aeea791e479df0dd1)), refs [#150](https://github.com/Sycatle/senior-mode/issues/150)
* **issue:** --no-advisory for a risk that is not a flaw of our own code ([d2a15d3](https://github.com/Sycatle/senior-mode/commit/d2a15d38ffefdca63ca2f73baf20434553455b90)), refs [#172](https://github.com/Sycatle/senior-mode/issues/172)
* **issue:** fingerprint a risk and open an advisory for a critical one ([2150990](https://github.com/Sycatle/senior-mode/commit/215099001969dc02bc85246fbb0e14e954ce6b56)), refs [#144](https://github.com/Sycatle/senior-mode/issues/144)
* **pick:** batch Ready S tickets whose Paths overlap, up to 3 per batch ([f70413a](https://github.com/Sycatle/senior-mode/commit/f70413a6734f564d3d2a8fee6f0da1c00b1be3d2)), refs [#189](https://github.com/Sycatle/senior-mode/issues/189)
* **publish:** set senior-mode/security, pending when the pass is due ([bc02fda](https://github.com/Sycatle/senior-mode/commit/bc02fda94ff4eb39cd869776e31d7c9dd1e25d45)), refs [#141](https://github.com/Sycatle/senior-mode/issues/141)
* **ready:** make tickets Ready by rule, otherwise needs-human ([a9c0371](https://github.com/Sycatle/senior-mode/commit/a9c03711434f27912165c220b5c1d2dbae54e9a1)), refs [#154](https://github.com/Sycatle/senior-mode/issues/154)
* **review:** apply a full Security section to every review ([3ecc37d](https://github.com/Sycatle/senior-mode/commit/3ecc37d4ee3eb3e5d91e738257beaa4907677b1c)), refs [#140](https://github.com/Sycatle/senior-mode/issues/140)
* **run:** check the plugin and probe the guards before starting ([0ed4163](https://github.com/Sycatle/senior-mode/commit/0ed4163fa0cac3dd83316480bbf3a62d71b23215))
* **run:** file open high and critical GitHub alerts as issues ([778eb78](https://github.com/Sycatle/senior-mode/commit/778eb78cc7e693553bdf12c91cc32cf3438379fa)), refs [#172](https://github.com/Sycatle/senior-mode/issues/172)
* **run:** merge only with ci, review and security green ([bd2d137](https://github.com/Sycatle/senior-mode/commit/bd2d13713a60d32a669a094b8a811c2b364b46ae)), refs [#141](https://github.com/Sycatle/senior-mode/issues/141)
* **run:** tell run sessions to file a risk outside the ticket ([3c2f312](https://github.com/Sycatle/senior-mode/commit/3c2f31203346db9a55aca9b2ec33b55073052191)), refs [#144](https://github.com/Sycatle/senior-mode/issues/144)
* **run:** tickets whose Paths overlap never run at the same time, a ticket without Paths runs alone ([610a31f](https://github.com/Sycatle/senior-mode/commit/610a31f697de1ea446535aa2b4bd115da6810e8e)), refs [#152](https://github.com/Sycatle/senior-mode/issues/152)
* **serve:** alerts by label, mention, webhook and a daily digest ([01184ff](https://github.com/Sycatle/senior-mode/commit/01184ffaa13dc35e50aff0fed5ab5e0f48b59e2b)), refs [#155](https://github.com/Sycatle/senior-mode/issues/155)
* **serve:** poll the board and launch ticket sessions within ceilings ([43b35dc](https://github.com/Sycatle/senior-mode/commit/43b35dc0b5cfba4223f8e41ff980762fcd3d7fd3)), refs [#149](https://github.com/Sycatle/senior-mode/issues/149) [#156](https://github.com/Sycatle/senior-mode/issues/156)
* **setup:** a Paths text field on the board, filled by issue create --paths and copied at framing ([edacbd7](https://github.com/Sycatle/senior-mode/commit/edacbd7a9b5db86c08fdadc757b2f45a952d4195)), refs [#174](https://github.com/Sycatle/senior-mode/issues/174)
* **setup:** CODEOWNERS from the protected zones, code owner review required ([77abaa1](https://github.com/Sycatle/senior-mode/commit/77abaa1d5fb88de3d7555390dfe6dabbc2c5ddb9)), refs [#171](https://github.com/Sycatle/senior-mode/issues/171)
* **setup:** protect .claude/secret-allowlist in every preset ([b42b388](https://github.com/Sycatle/senior-mode/commit/b42b38879aa0fb0f716e31b25c7440c136c29fd6)), refs [#143](https://github.com/Sycatle/senior-mode/issues/143)
* **setup:** require senior-mode/security in the ruleset ([7d28890](https://github.com/Sycatle/senior-mode/commit/7d28890775f5eefadeace47abd5f2c880a4e58ec)), refs [#141](https://github.com/Sycatle/senior-mode/issues/141)
* **setup:** turn on Dependabot, secret scanning and push protection ([98bc568](https://github.com/Sycatle/senior-mode/commit/98bc5684759b23bf76451cef5d67e14c476d563f)), refs [#172](https://github.com/Sycatle/senior-mode/issues/172)
* **start:** frame start and the run docs session use .git/senior-mode/worktrees ([704cd79](https://github.com/Sycatle/senior-mode/commit/704cd792b471cff5ef9878e91a0702239e8d8d05)), refs [#224](https://github.com/Sycatle/senior-mode/issues/224)
* **start:** give each session a slot with its own port, database and cache ([686803d](https://github.com/Sycatle/senior-mode/commit/686803d21c4befe97e9b42c0d913abeaa4a90512)), refs [#153](https://github.com/Sycatle/senior-mode/issues/153)
* **start:** ticket worktrees live under .git/senior-mode/worktrees ([c601a46](https://github.com/Sycatle/senior-mode/commit/c601a46a45e312f33f93feff02dedc2a96ce6283)), refs [#224](https://github.com/Sycatle/senior-mode/issues/224)
* **start:** worktrees live in the user's data dir, not under .git ([2ef9c2a](https://github.com/Sycatle/senior-mode/commit/2ef9c2a39145b22e0e855ecc51d42af0a58eec3b)), refs [#224](https://github.com/Sycatle/senior-mode/issues/224)
* **status:** report stale pull requests, branches with no pull request, superseded pull requests and orphan tickets ([9160a94](https://github.com/Sycatle/senior-mode/commit/9160a94b614d9c6ffaee21dd18cf652a113d098d)), refs [#226](https://github.com/Sycatle/senior-mode/issues/226)
* **status:** show when the dependency audit is off ([d7391aa](https://github.com/Sycatle/senior-mode/commit/d7391aae8df9ec9b5a02eae40eec657a117a2646)), refs [#142](https://github.com/Sycatle/senior-mode/issues/142)


### Bug Fixes

* **check:** a URL password is a template only when the whole of it is one template form ([1089a80](https://github.com/Sycatle/senior-mode/commit/1089a80d935dc0ad260f4e6012f9d7227269fb50)), refs [#221](https://github.com/Sycatle/senior-mode/issues/221)
* **check:** audit a requirements.txt that pip-audit skips dependencies of ([7b39bcd](https://github.com/Sycatle/senior-mode/commit/7b39bcdd68e15cef895272686ec52c68103c98a0)), refs [#142](https://github.com/Sycatle/senior-mode/issues/142)
* **check:** lift a private key by the whole key, cover more secrets ([90ecb49](https://github.com/Sycatle/senior-mode/commit/90ecb49287aedabee06e826d21b47deb8281f317)), refs [#143](https://github.com/Sycatle/senior-mode/issues/143)
* **check:** secret scan reads JWTs and empty-user URLs, and costs one pass per pattern ([2a63255](https://github.com/Sycatle/senior-mode/commit/2a63255aaab290bd4eddfc73c61947b0554c1485)), refs [#203](https://github.com/Sycatle/senior-mode/issues/203)
* **check:** skip a URL password only when it is a template or an exact placeholder word ([8efc1e7](https://github.com/Sycatle/senior-mode/commit/8efc1e7c7819ed675eee880079a974d6c3ca84b3)), refs [#221](https://github.com/Sycatle/senior-mode/issues/221)
* **clean:** keep long-lived, base and protected branches; prune tracking refs first ([c79b914](https://github.com/Sycatle/senior-mode/commit/c79b9144c1a293510a77b609d45892473c0e4094)), refs [#225](https://github.com/Sycatle/senior-mode/issues/225)
* **clean:** narrow the docs branch pattern, keep items when the fetch or the protected list fails ([3e21d30](https://github.com/Sycatle/senior-mode/commit/3e21d30569f6c8854a28798f7ce7caee9e91fa78)), refs [#243](https://github.com/Sycatle/senior-mode/issues/243)
* **e2e:** keep the e2e lock out of a shared /tmp path ([50d2651](https://github.com/Sycatle/senior-mode/commit/50d26511ae5677e0ed9713d77477dc5169122471)), refs [#119](https://github.com/Sycatle/senior-mode/issues/119)
* **guard-bash:** deny hooksPath through env or empty value, gh alias and wrapped merges ([caa57b0](https://github.com/Sycatle/senior-mode/commit/caa57b00a8eedd6fdc3b391c741858d82146be7e)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **guard-bash:** drop an unquoted backslash before any character ([d7d7f73](https://github.com/Sycatle/senior-mode/commit/d7d7f7386e15388a5bda93c032597a0d77333f1b)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **guard-bash:** fail closed on an unreadable gh api method and GIT_CONFIG_PARAMETERS ([4cac722](https://github.com/Sycatle/senior-mode/commit/4cac722f30ae7deebf896b798555c8091466ffa5)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **guard-bash:** keep an escaped space or quote and read endpoints without backslashes ([d37ef5c](https://github.com/Sycatle/senior-mode/commit/d37ef5cbdc118b1fa5ca1e63c41e6d348f1f87a1)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **guard-bash:** keep split words denied and read the whole command on odd quoting ([5d17f02](https://github.com/Sycatle/senior-mode/commit/5d17f025699b6564ed296161d2787e07fab8c92a)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **guard:** any case of PUT on the merge endpoint, ruleset mutations in a run ([dc90c9b](https://github.com/Sycatle/senior-mode/commit/dc90c9bc9b06419b9b5c1ff53f9ec515891912e2)), refs [#116](https://github.com/Sycatle/senior-mode/issues/116)
* **guard:** deny core.hooksPath, ruleset and protection writes, variable merge paths ([b569be9](https://github.com/Sycatle/senior-mode/commit/b569be9bae88eb507cacde7a9258ee0e2c99b425)), refs [#116](https://github.com/Sycatle/senior-mode/issues/116)
* **guard:** follow a leading cd when resolving the branch of a push ([bce9c2a](https://github.com/Sycatle/senior-mode/commit/bce9c2ab7fba807c3f4c240bb1166df5fc237ae4)), refs [#245](https://github.com/Sycatle/senior-mode/issues/245)
* **hooks:** allow a ref of variables around a slash, a -- message, git dir recovery ops and dry runs ([fde0fab](https://github.com/Sycatle/senior-mode/commit/fde0fab15e6e0917aeea8b34d2f3947ae8d8f15a)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** guard-bash denies a config key split by a variable ([3eb79dd](https://github.com/Sycatle/senior-mode/commit/3eb79ddde644dbe4a9b0130deeffc4205263bcd0)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** guard-bash denies abbreviations of the denied git long options ([4557f51](https://github.com/Sycatle/senior-mode/commit/4557f514ba15c9dcb3757a96026bd6354c11458b)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** guard-bash denies git config indirections and a git word split by a variable ([eebb582](https://github.com/Sycatle/senior-mode/commit/eebb58237fcc6eea5e04086a880d900f7831a59e)), refs [#228](https://github.com/Sycatle/senior-mode/issues/228)
* **hooks:** guard-bash no longer splits-checks a gh api endpoint, and reads an alias in GIT_CONFIG_PARAMETERS ([a8a1fa6](https://github.com/Sycatle/senior-mode/commit/a8a1fa6f3886fd5fb048456a317a45669c8ee05a)), refs [#228](https://github.com/Sycatle/senior-mode/issues/228)
* **hooks:** guard-bash reads a gh api variable endpoint, a merge followed by ; or |, and a GET with an odd filter ([fbbfe87](https://github.com/Sycatle/senior-mode/commit/fbbfe87f28e8741fd1716000b655bf08463961f6)), refs [#228](https://github.com/Sycatle/senior-mode/issues/228)
* **hooks:** guard-bash reads a split default branch, short flags in aliases, NOSYSTEM and partial endpoints ([8dc6558](https://github.com/Sycatle/senior-mode/commit/8dc65582e343e3ba01899fb02950eb25ca655c59)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** quote the alias key kind in guard-bash for shellcheck ([16a03e0](https://github.com/Sycatle/senior-mode/commit/16a03e074f54a714d29cc2f7ff10ebd1a117c7c9)), refs [#228](https://github.com/Sycatle/senior-mode/issues/228)
* **hooks:** satisfy shellcheck in guard-bash for the glob matches ([83ee8f0](https://github.com/Sycatle/senior-mode/commit/83ee8f0ac8afe7c0fb728f6f673716179d876511)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** self-protect covers HEAD, packed-refs, info/, modules/, ref discards and a cd ([6903c35](https://github.com/Sycatle/senior-mode/commit/6903c357400585f119e9c259801ef5f50c7916e1)), refs [#235](https://github.com/Sycatle/senior-mode/issues/235)
* **hooks:** self-protect denies rm -rf of .git/refs, objects and worktrees ([353c53e](https://github.com/Sycatle/senior-mode/commit/353c53ee7f54ae04a7f1d55d3da8e668ea528354)), refs [#228](https://github.com/Sycatle/senior-mode/issues/228)
* **issue:** a fingerprint matches only its security-id on a security issue ([0e7618e](https://github.com/Sycatle/senior-mode/commit/0e7618e4f9327ac156ad2563627593909e99ced5)), refs [#144](https://github.com/Sycatle/senior-mode/issues/144)
* **issue:** show optional --priority and the risk flags in usage, point an old config to setup github ([271276e](https://github.com/Sycatle/senior-mode/commit/271276eac3b008a18e40b5d3437092bf71e5c505)), refs [#197](https://github.com/Sycatle/senior-mode/issues/197)
* **next:** wait for the agent before running check ([5794bdc](https://github.com/Sycatle/senior-mode/commit/5794bdce20c8d96dca5df304a60af9962951bf27)), refs [#246](https://github.com/Sycatle/senior-mode/issues/246)
* **publish:** never overwrite a security status that is not publish's own ([ea51de8](https://github.com/Sycatle/senior-mode/commit/ea51de869ddafaad6d679709c9227704ecf2dae0)), refs [#141](https://github.com/Sycatle/senior-mode/issues/141)
* **review:** file out-of-scope defects as issues and label through the REST API ([3975460](https://github.com/Sycatle/senior-mode/commit/397546038e629510d23e03daa5ad1ca664aecade)), refs [#248](https://github.com/Sycatle/senior-mode/issues/248)
* **run:** bound and record the docs session after merges ([7a2c7e6](https://github.com/Sycatle/senior-mode/commit/7a2c7e6d8a44ec7e0280f6c84a7f4f0cac1011d5)), refs [#120](https://github.com/Sycatle/senior-mode/issues/120)
* **run:** count only the settings ticket worktrees have, probe in a worktree ([47f0350](https://github.com/Sycatle/senior-mode/commit/47f0350fa4bde2fee32c4a92f9d8d0fd2451144d))
* **run:** fail a ticket at once when its session window does not start ([cdaf316](https://github.com/Sycatle/senior-mode/commit/cdaf316005566e08756f42c0005f45c80f4dd7d9)), refs [#201](https://github.com/Sycatle/senior-mode/issues/201)
* **run:** kill a session that outlives autonomy.sessionTimeout ([ed71c67](https://github.com/Sycatle/senior-mode/commit/ed71c674e74dd43041accdb29c0ddd5734e03f93)), refs [#115](https://github.com/Sycatle/senior-mode/issues/115)
* **run:** kill only a process group that is the session's, cap sessionTimeout ([93ad8ec](https://github.com/Sycatle/senior-mode/commit/93ad8ec051d5f65b012db3603e261ebce0b05812)), refs [#115](https://github.com/Sycatle/senior-mode/issues/115)
* **run:** no merge when the base branch has no protected zones to read ([0d91223](https://github.com/Sycatle/senior-mode/commit/0d912238d89b0c848d2279b393e0c338a6a58da0)), refs [#116](https://github.com/Sycatle/senior-mode/issues/116)
* **run:** read the managed settings when checking the plugin is enabled ([a0a8e0a](https://github.com/Sycatle/senior-mode/commit/a0a8e0ac085e3225d08ac40b6461db2383c8eb08)), refs [#209](https://github.com/Sycatle/senior-mode/issues/209)
* **run:** report a dead docs script as such and never poll past the timeout ([8da52ec](https://github.com/Sycatle/senior-mode/commit/8da52ec207bf0294c605124b2792e0bda9d2d8d5)), refs [#214](https://github.com/Sycatle/senior-mode/issues/214)
* **run:** report a merged ticket whose Status could not be set Done ([6887ee4](https://github.com/Sycatle/senior-mode/commit/6887ee4c1562e6df7c0892f72596a466c2931532)), refs [#161](https://github.com/Sycatle/senior-mode/issues/161)
* **run:** say tmux's error output, not a session log, when a window did not start ([dc1fde9](https://github.com/Sycatle/senior-mode/commit/dc1fde9bc9e5973108ccfc83903602ea21a50b30)), refs [#201](https://github.com/Sycatle/senior-mode/issues/201)
* **run:** set a delivered ticket In review itself ([d064aaf](https://github.com/Sycatle/senior-mode/commit/d064aaf46e9c79aef331cf3efc391859c86a6ddc)), refs [#261](https://github.com/Sycatle/senior-mode/issues/261)
* **run:** skip the wip limit only with the run's token ([3612790](https://github.com/Sycatle/senior-mode/commit/36127907866746fccfe4a736d42de5722a8292cf))
* **run:** stop the guard probe with its processes, back off after a failure ([752291a](https://github.com/Sycatle/senior-mode/commit/752291a3310194511260d6f79d0bda83127dd3d2)), refs [#209](https://github.com/Sycatle/senior-mode/issues/209)
* **run:** the ticket loop notices a dead session and bounds its poll ([9a8ee0b](https://github.com/Sycatle/senior-mode/commit/9a8ee0b6c6c66e7b6297a827337d6573e60467d1)), refs [#242](https://github.com/Sycatle/senior-mode/issues/242)
* **schedule:** stop when crontab -l fails for a real reason ([19317b0](https://github.com/Sycatle/senior-mode/commit/19317b0e69a0a8b5a6e475e6061de99387b9dd01)), refs [#118](https://github.com/Sycatle/senior-mode/issues/118)
* **self-protect:** deny a glob under .git and see through wrapper options ([7a0dad0](https://github.com/Sycatle/senior-mode/commit/7a0dad0af832780cf10c6acc2be94f6c9236ccbc)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **self-protect:** deny chmod on, removal of and copy into .git, and config.worktree ([48bb4a6](https://github.com/Sycatle/senior-mode/commit/48bb4a688717b9a02ec7aa3a68e1206ab801993f)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **self-protect:** drop a backslash before a letter outside quotes ([32d1bb2](https://github.com/Sycatle/senior-mode/commit/32d1bb2a76347fe0b60de13fc374f381dc86c931)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **self-protect:** drop an unquoted backslash before any character ([9e5549b](https://github.com/Sycatle/senior-mode/commit/9e5549b9c770d07a37da3f897187a70b6fc695d8)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **self-protect:** keep an escaped space or quote as one character ([a55a606](https://github.com/Sycatle/senior-mode/commit/a55a6064efe24bdcd39a0aeebf5772280417bdbb)), refs [#194](https://github.com/Sycatle/senior-mode/issues/194)
* **self-protect:** the git hooks and config guard the run ([5989141](https://github.com/Sycatle/senior-mode/commit/5989141745efba0da79caec520d8fb8d23ad20ae)), refs [#116](https://github.com/Sycatle/senior-mode/issues/116)
* **setup:** CODEOWNERS refuses a shadow, says nothing is enforced yet, records dropped globs ([74842ae](https://github.com/Sycatle/senior-mode/commit/74842ae4f904a3ddd6920898a38f71564c30a1c3)), refs [#202](https://github.com/Sycatle/senior-mode/issues/202)
* **setup:** git-ignore the agent memory so the checkout stays clean ([3505c99](https://github.com/Sycatle/senior-mode/commit/3505c99dbd8f662d533d4e489c2a675dd54371ad)), refs [#247](https://github.com/Sycatle/senior-mode/issues/247)
* **setup:** keep code owner review when the current ruleset cannot be read ([5ae64b0](https://github.com/Sycatle/senior-mode/commit/5ae64b0c40a9e565b40ec7074ef2b26f4f5b988a)), refs [#220](https://github.com/Sycatle/senior-mode/issues/220)
* **setup:** leave Dependabot security updates off and write no dependabot.yml ([d63a5bd](https://github.com/Sycatle/senior-mode/commit/d63a5bd66e40b9de9b765501a84a3ab642484832)), refs [#222](https://github.com/Sycatle/senior-mode/issues/222)
* **setup:** never lower code owner review on the ruleset ([f7910f1](https://github.com/Sycatle/senior-mode/commit/f7910f1b4f705f92ffe623d041ee3fcbc45e0d78)), refs [#220](https://github.com/Sycatle/senior-mode/issues/220)
* **setup:** protect .claude/senior-mode.json in the go, python and rust presets ([f7c3dc4](https://github.com/Sycatle/senior-mode/commit/f7c3dc4e6833d6993d5e1aa2b9b07abc69c75450)), refs [#203](https://github.com/Sycatle/senior-mode/issues/203)
* **setup:** read only a 404 from the contents API as an absent CODEOWNERS ([581b427](https://github.com/Sycatle/senior-mode/commit/581b4276b434f5390c7dc5dccbddde8522080bcb)), refs [#220](https://github.com/Sycatle/senior-mode/issues/220)
* **setup:** relay the built-in workflows that are off ([ec5cdd2](https://github.com/Sycatle/senior-mode/commit/ec5cdd24c6f599c0dc5be9106134902d944e2a36)), refs [#162](https://github.com/Sycatle/senior-mode/issues/162)
* **setup:** require code owner review only when CODEOWNERS owns a zone ([ae78a92](https://github.com/Sycatle/senior-mode/commit/ae78a92a5f0d8ad93514d0e649268d719fda04c2)), refs [#220](https://github.com/Sycatle/senior-mode/issues/220)
* **setup:** setup repo says to rerun setup github when protected has no CODEOWNERS block ([a689e40](https://github.com/Sycatle/senior-mode/commit/a689e40a1b3c36e2ac08ca736101b6f11d4535de)), refs [#202](https://github.com/Sycatle/senior-mode/issues/202)
* **status:** an orphan's activity is the later of its issue and its board item; a Supersedes in a code fence does not count ([8d41ed1](https://github.com/Sycatle/senior-mode/commit/8d41ed1aef30469d17e4327bccbb35beb47caa25)), refs [#226](https://github.com/Sycatle/senior-mode/issues/226)
* **status:** keep orphan_check clear of shellcheck SC2015 ([7a179f5](https://github.com/Sycatle/senior-mode/commit/7a179f5f4c23bfc1ed32d6f5b8244716ee91feb5)), refs [#226](https://github.com/Sycatle/senior-mode/issues/226)


### Performance Improvements

* **check:** time each check and narrow a push to its changed paths ([1ffaa51](https://github.com/Sycatle/senior-mode/commit/1ffaa513ededb69a4b26d6bff95631830bfb4b45)), refs [#231](https://github.com/Sycatle/senior-mode/issues/231)

## [0.2.0](https://github.com/Sycatle/senior-mode/compare/senior-mode--v0.1.0...senior-mode--v0.2.0) (2026-11-22)


### ⚠ BREAKING CHANGES

* **config:** autonomy.autoMerge is no longer read; use autonomy.merge.

### Features

* **bin:** add a statusline and let setup install it ([fbfe27f](https://github.com/Sycatle/senior-mode/commit/fbfe27f9421c580bf31a21d329dcd8f7269b796a)), refs [#75](https://github.com/Sycatle/senior-mode/issues/75)
* **bin:** add agent.command to choose the headless CLI of run ([4620312](https://github.com/Sycatle/senior-mode/commit/46203128b7fb9ccbe2c167e2a3497bcb6073815a)), refs [#92](https://github.com/Sycatle/senior-mode/issues/92)
* **bin:** add item get to read a ticket's board fields ([f2ef503](https://github.com/Sycatle/senior-mode/commit/f2ef503eb3639b8106e99f8c7f19c3ff2f5f11cb)), refs [#103](https://github.com/Sycatle/senior-mode/issues/103)
* **bin:** add pick and status commands ([6593ee7](https://github.com/Sycatle/senior-mode/commit/6593ee718feaa052eb64b300e3a7853d1b1f7834)), refs [#75](https://github.com/Sycatle/senior-mode/issues/75)
* **bin:** add start to open a ticket's worktree and branch ([78405cd](https://github.com/Sycatle/senior-mode/commit/78405cda2d99a248bc8cdbfbd200896040b91164)), refs [#89](https://github.com/Sycatle/senior-mode/issues/89)
* **bin:** add the retro command gathering the facts of a period ([7eb6eca](https://github.com/Sycatle/senior-mode/commit/7eb6eca5ff836b411c91c6238addc9520d4d1d8d))
* **bin:** schedule a daily run with a systemd user timer or cron ([ed82002](https://github.com/Sycatle/senior-mode/commit/ed820027943bcc67cfb18d282a4221ecb9e9a45a))
* **check:** show why a check was skipped ([6756bb7](https://github.com/Sycatle/senior-mode/commit/6756bb7958581597a2ea5e37bc10ea5ab57c28f6)), refs [#87](https://github.com/Sycatle/senior-mode/issues/87)
* **cli:** add senior-mode protected to list changed protected files ([7bed9b1](https://github.com/Sycatle/senior-mode/commit/7bed9b121419fa210ebddfdba3242e42d2081f88))
* **cli:** deliver Ready tickets autonomously with senior-mode run ([bbda64f](https://github.com/Sycatle/senior-mode/commit/bbda64fa79f3a09d1c176b72e480f00bf6789778)), refs [#88](https://github.com/Sycatle/senior-mode/issues/88)
* **cli:** share e2e.slots end-to-end runs per machine with e2e-lock ([b0215fd](https://github.com/Sycatle/senior-mode/commit/b0215fd62b0cbb71d3d373804c61f5eec84f8748)), refs [#88](https://github.com/Sycatle/senior-mode/issues/88)
* **config:** rename autonomy.autoMerge to autonomy.merge, off by default ([6031273](https://github.com/Sycatle/senior-mode/commit/6031273de134345c8855787f2b8026289a8e797d)), refs [#88](https://github.com/Sycatle/senior-mode/issues/88)
* **docs:** add a skill that keeps the living docs current after a merge ([70202f8](https://github.com/Sycatle/senior-mode/commit/70202f8869bd5f7df96ab73940ab60734abc3eed))
* **hooks:** deny edits to workflows, .claude and .githooks during a run ([4127e4e](https://github.com/Sycatle/senior-mode/commit/4127e4ec3f080dbac8646385944342859242f5ce)), refs [#71](https://github.com/Sycatle/senior-mode/issues/71)
* **hooks:** deny reading secrets with a PreToolUse guard ([e541ac6](https://github.com/Sycatle/senior-mode/commit/e541ac62b4ac21dee66c4ce5ffec355d235dcc0d)), refs [#73](https://github.com/Sycatle/senior-mode/issues/73)
* **review:** fold explain, UI and dependencies-and-data checks into review ([0b9d3c2](https://github.com/Sycatle/senior-mode/commit/0b9d3c2df04caca2da409d888c945fc71f534e4a))
* **review:** use senior-mode protected for the needs-human verdict ([43faf26](https://github.com/Sycatle/senior-mode/commit/43faf263dc9e3bf3bd7dbd152005c066721bde8c))
* **run:** set the ticket Done after a merge ([ef05c60](https://github.com/Sycatle/senior-mode/commit/ef05c6072206bbc1ea3e03659429c3f0a3302b5c)), refs [#123](https://github.com/Sycatle/senior-mode/issues/123)
* **setup:** add the environment guard ([097442f](https://github.com/Sycatle/senior-mode/commit/097442f3212aca2f9cfa96bc5eaffc57c85c1845)), refs [#87](https://github.com/Sycatle/senior-mode/issues/87)
* **setup:** add the go preset ([a75f423](https://github.com/Sycatle/senior-mode/commit/a75f42350298471748ee52ce05a2d017b22edf29)), refs [#72](https://github.com/Sycatle/senior-mode/issues/72)
* **setup:** add the python preset ([5f4783c](https://github.com/Sycatle/senior-mode/commit/5f4783c16545c39316abc9b2925b7b3a5a451ec6)), refs [#72](https://github.com/Sycatle/senior-mode/issues/72)
* **setup:** add the rust preset ([290b4c1](https://github.com/Sycatle/senior-mode/commit/290b4c10a5d504557bd09b56995f5f91e94f5230)), refs [#72](https://github.com/Sycatle/senior-mode/issues/72)
* **setup:** advise keeping only dev-only secrets on agent machines ([237c65b](https://github.com/Sycatle/senior-mode/commit/237c65b9c446ffd471cd407417c2a9692f3544c3)), refs [#73](https://github.com/Sycatle/senior-mode/issues/73)
* **setup:** create docs/architecture.md from a template when absent ([5c5f576](https://github.com/Sycatle/senior-mode/commit/5c5f576681b403021f2bc3a002aa2d2f53f30e2e))
* **setup:** name the Project's built-in workflows that are off ([3ec9661](https://github.com/Sycatle/senior-mode/commit/3ec9661df11c288fea26566daa28ef75614c0f81))
* **setup:** protect the middleware in Next.js projects ([dffb09f](https://github.com/Sycatle/senior-mode/commit/dffb09faaf593eacca0a9ca74cc3256432d1f44c)), refs [#87](https://github.com/Sycatle/senior-mode/issues/87)
* **setup:** release from the Actions workflow in actions mode ([9547a9b](https://github.com/Sycatle/senior-mode/commit/9547a9bd1efd5f2b7b1cb6b68e7064843a05faa5)), refs [#55](https://github.com/Sycatle/senior-mode/issues/55)
* **setup:** run the checks on GitHub Actions when ci.mode is actions ([7e1b927](https://github.com/Sycatle/senior-mode/commit/7e1b9271daa96c9d4f348adb769e97c9775acefa)), refs [#32](https://github.com/Sycatle/senior-mode/issues/32)
* **setup:** write the preset's protected globs when the config has none ([3fffe32](https://github.com/Sycatle/senior-mode/commit/3fffe3242ce7cfbea19f604d7c88051cb5562210))
* **skills:** add the next command ([576147a](https://github.com/Sycatle/senior-mode/commit/576147a9f0ce688a7b38a83660f01c6007a763f2)), refs [#89](https://github.com/Sycatle/senior-mode/issues/89)
* **skills:** add the retro command ([c5050b7](https://github.com/Sycatle/senior-mode/commit/c5050b73bd8b65f09ce12e31a6455e62218abc42))
* **skills:** add the run command skill and document autonomous runs ([1d61891](https://github.com/Sycatle/senior-mode/commit/1d61891814a3c2450cf32d88872d5da634de86dd)), refs [#88](https://github.com/Sycatle/senior-mode/issues/88)
* **skills:** add the status command ([a122ee4](https://github.com/Sycatle/senior-mode/commit/a122ee42189f9da5ac70270d4ec027893fe658aa)), refs [#75](https://github.com/Sycatle/senior-mode/issues/75)
* **skills:** French triggers in skill descriptions ([29a9344](https://github.com/Sycatle/senior-mode/commit/29a9344fc08da7edc3acdbfee0df996a01af0432)), refs [#96](https://github.com/Sycatle/senior-mode/issues/96)
* **skills:** one rule for sessions without a human ([f9957ca](https://github.com/Sycatle/senior-mode/commit/f9957ca1f1a519867ebe728c7adb253e8f8db5a0)), refs [#107](https://github.com/Sycatle/senior-mode/issues/107)
* **start:** install dependencies in a new worktree ([8586768](https://github.com/Sycatle/senior-mode/commit/85867684361f321ec34c0919920b9ef0422119b6)), refs [#110](https://github.com/Sycatle/senior-mode/issues/110)
* **start:** refuse past the wip limit, runs excepted ([0db0c1b](https://github.com/Sycatle/senior-mode/commit/0db0c1b825975c806d0bebc5c32947c998d24417)), refs [#125](https://github.com/Sycatle/senior-mode/issues/125)
* **status:** report board drift and repair it with --fix ([7a80162](https://github.com/Sycatle/senior-mode/commit/7a80162109c4b48ac0ef35a3722f3b4ebbd3bd4d)), refs [#124](https://github.com/Sycatle/senior-mode/issues/124)
* **status:** show work in progress against the wip limit ([9df2f74](https://github.com/Sycatle/senior-mode/commit/9df2f74bf4a70017396f10fe35fb44a914da449c)), refs [#125](https://github.com/Sycatle/senior-mode/issues/125)
* **tdd:** add a refactor-only ticket mode ([244ad64](https://github.com/Sycatle/senior-mode/commit/244ad642fc78999f1aaec4210a08fc7d649bee3a))
* **templates:** say agent machines use development environments only ([65aaf91](https://github.com/Sycatle/senior-mode/commit/65aaf914fbdbf091a347f9e35063247c452a1cfb)), refs [#87](https://github.com/Sycatle/senior-mode/issues/87)


### Bug Fixes

* **agents:** pass exact board values and update a reused issue's body ([c608af3](https://github.com/Sycatle/senior-mode/commit/c608af3c9a1be567ced6b7d0494bc0a91e705567)), refs [#104](https://github.com/Sycatle/senior-mode/issues/104)
* **bin:** seed the release manifest from Cargo.toml, pyproject.toml and go tags ([e24a357](https://github.com/Sycatle/senior-mode/commit/e24a3574c4ae4105f5a2ed9104bee7054623364f)), refs [#99](https://github.com/Sycatle/senior-mode/issues/99)
* **config:** return an empty default for optional keys ([1e12a63](https://github.com/Sycatle/senior-mode/commit/1e12a6360b5f4d2efda0e780a059e0b1aae2c550)), refs [#98](https://github.com/Sycatle/senior-mode/issues/98)
* **frame:** a new S idea in a headless session creates its ticket ([7137409](https://github.com/Sycatle/senior-mode/commit/7137409c8c383f758d22941c5a16f412cf950b9e)), refs [#114](https://github.com/Sycatle/senior-mode/issues/114)
* **frame:** frame in its own worktree, name specs after the issue ([a4708ba](https://github.com/Sycatle/senior-mode/commit/a4708ba5eefd6ad6ee7c8d46b8f4b5c2510e54fb)), refs [#101](https://github.com/Sycatle/senior-mode/issues/101)
* **frame:** give an existing S issue a path to delivery ([b0b1dd4](https://github.com/Sycatle/senior-mode/commit/b0b1dd4915601e183e0476ac418affadb2bc7667)), refs [#102](https://github.com/Sycatle/senior-mode/issues/102)
* **hooks:** let agents write their project memory during a run ([fc4864a](https://github.com/Sycatle/senior-mode/commit/fc4864a19bbd15cfc01233a908474df8d755a285)), refs [#88](https://github.com/Sycatle/senior-mode/issues/88)
* **hooks:** let frame-guard exempt agent project memory ([6645a35](https://github.com/Sycatle/senior-mode/commit/6645a35824cd9d11df9278ebfbd89e611360e4f9)), refs [#105](https://github.com/Sycatle/senior-mode/issues/105)
* integrate feat/75-pick-status ([e317cfa](https://github.com/Sycatle/senior-mode/commit/e317cfafc5ab32ebabb9f5534dae01b53b187843))
* integrate feat/86-review-consolidation ([ba2c2ad](https://github.com/Sycatle/senior-mode/commit/ba2c2ada4f5979ce91e2141888dad1ce0db9601d))
* integrate feat/87-env-guard ([1afe4bd](https://github.com/Sycatle/senior-mode/commit/1afe4bd5f0c1fd908b99b9a8e62b6956a49fee7e))
* **presets:** protect proxy.* in Next.js projects ([3431253](https://github.com/Sycatle/senior-mode/commit/3431253486632db42b3bca984f0f687beb30f3fb)), refs [#106](https://github.com/Sycatle/senior-mode/issues/106)
* **run:** check protected zones before merging and deny merges in ticket sessions ([3bed96e](https://github.com/Sycatle/senior-mode/commit/3bed96e562c1a3d6ab13abe25eb19c12cbbae535))
* **run:** write per-ticket outcomes where retro reads them ([fb13854](https://github.com/Sycatle/senior-mode/commit/fb13854ecce666467f9c119a45e507282448c51c)), refs [#93](https://github.com/Sycatle/senior-mode/issues/93)
* **setup:** check pushes to the real default branch in the Actions workflow ([b7d3fad](https://github.com/Sycatle/senior-mode/commit/b7d3fad144d5a57e1e83711002a74ef059a2e6d7)), refs [#56](https://github.com/Sycatle/senior-mode/issues/56)
* **setup:** disable only the repository's own workflows and ask the CI mode first ([e14c834](https://github.com/Sycatle/senior-mode/commit/e14c83437323e01ce690fde5af4b6cebf1b97b48))
* **setup:** keep releases from being cancelled and say how release PRs get CI ([01282a9](https://github.com/Sycatle/senior-mode/commit/01282a915be3a99660f0f4af250b46629a1eba43))
* **setup:** move wording into a reference file, keep SKILL.md small ([8855bc2](https://github.com/Sycatle/senior-mode/commit/8855bc267185628a22844e11c2a9ad1df9acb453)), refs [#97](https://github.com/Sycatle/senior-mode/issues/97)
* **setup:** propose the project language, import AGENTS.md, scope the status line ([65949da](https://github.com/Sycatle/senior-mode/commit/65949da6e21f3c3bb05f84042de0702f3a1f2bcd)), refs [#109](https://github.com/Sycatle/senior-mode/issues/109)
* **setup:** record and warn when GitHub Free refuses the ruleset ([f9617a7](https://github.com/Sycatle/senior-mode/commit/f9617a7e1cdd0482a84b033d87e2ae54af727bde)), refs [#76](https://github.com/Sycatle/senior-mode/issues/76)
* **setup:** report missing commands only for the node presets ([26406dd](https://github.com/Sycatle/senior-mode/commit/26406ddb49f90891f68fe98478df6ca93d4c1185)), refs [#72](https://github.com/Sycatle/senior-mode/issues/72)
* **setup:** run next typegen before typecheck from Next.js 15.5 ([519dfa0](https://github.com/Sycatle/senior-mode/commit/519dfa06bdbacfabbbc4e4c425193edc9069806e)), refs [#112](https://github.com/Sycatle/senior-mode/issues/112)
* **setup:** say plainly how disabled workflows come back ([d3302f1](https://github.com/Sycatle/senior-mode/commit/d3302f152e46d7dda7deb635d89b3000a999398c))
* **start:** keep branch names ASCII whatever the locale ([d16ea03](https://github.com/Sycatle/senior-mode/commit/d16ea0399ff2aa28fe772e0c1fa4829d09efd854)), refs [#111](https://github.com/Sycatle/senior-mode/issues/111)
* **triage:** size by risk, a read-only endpoint without data is not L ([4340fe7](https://github.com/Sycatle/senior-mode/commit/4340fe7cf5227840b008bff9ae28bfb5f36e3f69)), refs [#108](https://github.com/Sycatle/senior-mode/issues/108)

## 0.1.0 (2026-11-17)


### Features

* add plugin manifest and marketplace ([21e328a](https://github.com/Sycatle/senior-mode/commit/21e328ab12b56dc7dc7becd72094062456fede55))
* **agents:** add the specialised team ([d7c87f7](https://github.com/Sycatle/senior-mode/commit/d7c87f78aff76a12127e9d07cef2f69ac9760427))
* **bin:** create a ticket with its board fields and links in one call ([7a5fb5c](https://github.com/Sycatle/senior-mode/commit/7a5fb5ce8bc177fd69220facaaf99c50cec722a5))
* **bin:** publish releases with release-please from the terminal ([f608370](https://github.com/Sycatle/senior-mode/commit/f60837007a9c51e2a863d64642c2270bfbc8c3a9)), refs [#18](https://github.com/Sycatle/senior-mode/issues/18)
* **bin:** read the project config and set Project fields ([11a31fc](https://github.com/Sycatle/senior-mode/commit/11a31fc67e1e3a99e590d43e88b4f659fcd15ad3))
* **bin:** run checks locally and publish them as a commit status ([b83ca08](https://github.com/Sycatle/senior-mode/commit/b83ca08684eae93fb49a7ad35b187c794bc047ef))
* **bin:** set up a repository's documents and checks ([84aa986](https://github.com/Sycatle/senior-mode/commit/84aa986cd2fe27bd27bb5fc0b248da993316e359))
* **bin:** set up the GitHub side of a project ([8876a7c](https://github.com/Sycatle/senior-mode/commit/8876a7c5c56a197eac00aa642ec412451aeac282))
* **frame:** turn an idea into a spec, ADRs and tickets ([20d1d73](https://github.com/Sycatle/senior-mode/commit/20d1d73c383db8c6f10d7f11fe91fdc411763575)), refs [#14](https://github.com/Sycatle/senior-mode/issues/14)
* **hooks:** deny git commands that skip checks or rewrite shared history ([f5ab777](https://github.com/Sycatle/senior-mode/commit/f5ab777e24f551b4d614c90741bfe3473a3b1324))
* **hooks:** refuse to finish with unverified edits ([def5f91](https://github.com/Sycatle/senior-mode/commit/def5f91830632b67d7ceb8ec7ddf3cb683dd2a7d))
* **hooks:** start each session with the current ticket ([97e6bbd](https://github.com/Sycatle/senior-mode/commit/97e6bbdd759098cc8d9c31900efdc16ad5f36d57))
* **presets:** set up TypeScript projects from their own scripts ([4655012](https://github.com/Sycatle/senior-mode/commit/4655012b9dd2845620b2f5211a497f18770d4275))
* **setup:** name the package.json preset node and report its language ([76633ff](https://github.com/Sycatle/senior-mode/commit/76633ffd36641bb7a8bae240a3fdf302def6513f)), refs [#42](https://github.com/Sycatle/senior-mode/issues/42)
* **skills:** add the delivery disciplines ([71195a4](https://github.com/Sycatle/senior-mode/commit/71195a43b37c37348ad373850cb392c649542a2d))
* **skills:** add the planning disciplines ([80da887](https://github.com/Sycatle/senior-mode/commit/80da887ba74c6ecb4c76584dd9e61ef856c93a95))
* **skills:** add the setup command ([ff1ebff](https://github.com/Sycatle/senior-mode/commit/ff1ebffcb9dbf4aecc1a28eb57e1aa2bb70e2c0a))


### Bug Fixes

* **bin:** close the gaps left in setup repo after review ([c6dbd0b](https://github.com/Sycatle/senior-mode/commit/c6dbd0baf8c4c5ab7be328bc8b8fc3e37722769f))
* **bin:** keep a reused ticket's status and set its fields at once ([bc0ecc1](https://github.com/Sycatle/senior-mode/commit/bc0ecc135216a5e2da5bb94dd86ef7be3af64c9d))
* **bin:** keep setup repo from losing user content or passing bad commits ([6055da4](https://github.com/Sycatle/senior-mode/commit/6055da40a81ac005eed4df97134eb44a75afced1))
* **bin:** let the first push reach an empty origin ([78f142a](https://github.com/Sycatle/senior-mode/commit/78f142a4a168fd5aed4fe26b5bd0271961090c45))
* **bin:** make setup github safe on existing repositories ([dd1a383](https://github.com/Sycatle/senior-mode/commit/dd1a3830400571adbcdfdfec10d6c1faefcabd1f))
* **bin:** pass reused tickets' label names whole ([cd609e9](https://github.com/Sycatle/senior-mode/commit/cd609e9996be3eeceb8c2b14bc256451d7f43145))
* **bin:** remove the release token file when the run is interrupted ([6dd0de7](https://github.com/Sycatle/senior-mode/commit/6dd0de72fae59b5b3c9c6023942e95f40f57b46f))
* **bin:** retry GitHub calls that fail transiently ([e857652](https://github.com/Sycatle/senior-mode/commit/e857652b04e742f7c3a6f30cb9cca74e86239f12))
* **bin:** stop setup when a Project command fails ([9179b52](https://github.com/Sycatle/senior-mode/commit/9179b52b57944a35d506f7763958a79a27c5cf03))
* **bin:** swap a reused ticket's type label and document several fields ([16045bb](https://github.com/Sycatle/senior-mode/commit/16045bb878c928bf35b4b73dda8344eeda033df0))
* **check:** keep git's hook environment out of the checks ([5c5233f](https://github.com/Sycatle/senior-mode/commit/5c5233ffe1dbd2e5918fb29206590f0266e2e4ed)), refs [#46](https://github.com/Sycatle/senior-mode/issues/46)
* **frame:** accept docs/ reached through a symlinked project path ([74a2fd9](https://github.com/Sycatle/senior-mode/commit/74a2fd903f14a531c6a9a56a2f3ce604a6af2090))
* **frame:** hold subagents to docs/ too and leave the exit to the user ([2b471ae](https://github.com/Sycatle/senior-mode/commit/2b471ae8f09227ec20b26938ca84d9698bb06546))
* **frame:** read GitHub facts directly and wait for the merged spec ([7e4eaca](https://github.com/Sycatle/senior-mode/commit/7e4eaca3078afcd7ab53eadca947bce0695f47de))
* **frame:** refuse edits outside docs/ while framing ([42bbc1d](https://github.com/Sycatle/senior-mode/commit/42bbc1d62b2e71a7acc7c80e0d62b2306d795bc6)), refs [#36](https://github.com/Sycatle/senior-mode/issues/36)
* **frame:** reopen closed milestones and keep Ready behind the merged spec ([411a68f](https://github.com/Sycatle/senior-mode/commit/411a68f9f210f336a129e3d119c3fd39dbb3fb54))
* **frame:** reopen only chosen milestones and check Ready on GitHub ([a6c4aec](https://github.com/Sycatle/senior-mode/commit/a6c4aec837e7791cc4b3db51a045552087170054))
* **hooks:** catch admin merges split over lines or sent through the API ([7d0e3b8](https://github.com/Sycatle/senior-mode/commit/7d0e3b8fc2a9efe7d350c4a2ca7196675b2a2631))
* **hooks:** deny gh pr merge --admin to agents ([5a6ebf6](https://github.com/Sycatle/senior-mode/commit/5a6ebf6b84e97bb4c3173a8a9534a1e8ec0c3e5e)), refs [#30](https://github.com/Sycatle/senior-mode/issues/30)
* **hooks:** read quoted single words as plain arguments ([970fb0c](https://github.com/Sycatle/senior-mode/commit/970fb0cd5edadc51859c6e0382f9410b222dcf9a))
* **presets:** fall back to tsc only when typescript is installed ([67259c2](https://github.com/Sycatle/senior-mode/commit/67259c291203de7788bc4f39d3c4e5d40235f840))
* **setup:** bump a package.json version instead of releasing it again ([3a10df1](https://github.com/Sycatle/senior-mode/commit/3a10df15f3a37034e9aeb85ba18f7cc42dcf3b12)), refs [#45](https://github.com/Sycatle/senior-mode/issues/45)
* **setup:** never let the typecheck fallback download a package ([54cf01a](https://github.com/Sycatle/senior-mode/commit/54cf01a1a30d9cdaf18ff36e063074864cbc3a9e)), refs [#42](https://github.com/Sycatle/senior-mode/issues/42)
* **setup:** start adopted projects at 0.1.0 instead of 1.0.0 ([8f52824](https://github.com/Sycatle/senior-mode/commit/8f52824c110fe1d5c7d9bcbd97768e26b682a2ec)), refs [#41](https://github.com/Sycatle/senior-mode/issues/41)
