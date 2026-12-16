# Changelog

## [1.6.2](https://github.com/wsdjeg/job.nvim/compare/v1.6.1...v1.6.2) (2026-12-16)


### Tests

* wait for scheduled stdout callbacks before asserting ([d7f3257](https://github.com/wsdjeg/job.nvim/commit/d7f3257d88c257b5681a080e65afb48d6383fffd))

## [1.6.1](https://github.com/wsdjeg/job.nvim/compare/v1.6.0...v1.6.1) (2026-12-13)


### Bug Fixes

* append partial line instead of overwriting in buffered_data ([d2d0cba](https://github.com/wsdjeg/job.nvim/commit/d2d0cbacbb94b9a845a77e862bbc8f758bc6c042))
* flush pending stdin writes before closing the pipe ([1c23a41](https://github.com/wsdjeg/job.nvim/commit/1c23a41e3627ab722ac164653715e5178a419060))
* improved code, normalized all comments and type annotations ([8e46d65](https://github.com/wsdjeg/job.nvim/commit/8e46d652daab550ad2e52b39d88fdba5369d9f1d))
* improved/corrected annotations, small code corrections ([#12](https://github.com/wsdjeg/job.nvim/issues/12)) ([437fbfd](https://github.com/wsdjeg/job.nvim/commit/437fbfd10e449dbe25156250eec5e1ad5a24c8ec))
* **makefile:** add `--clean` to avoid configuration conflicts ([b70c05b](https://github.com/wsdjeg/job.nvim/commit/b70c05b00ccbbedfb81bf1aa8c5e8aed4442cf91))
* skip preview commit ([00038b1](https://github.com/wsdjeg/job.nvim/commit/00038b1da18d520f89a48d399c16d7b14467741e))


### Code Refactoring

* reduce duplication, fix memory leak and logic error ([0ba020c](https://github.com/wsdjeg/job.nvim/commit/0ba020c326b6513f2554f8d5f69408561acb46d5))


### Documentation

* **readme:** add install instructions for `vim.pack` ([#16](https://github.com/wsdjeg/job.nvim/issues/16)) ([64d20df](https://github.com/wsdjeg/job.nvim/commit/64d20dfc098c2222366a313c873457baa211a495))
* **readme:** add job.pid() documentation ([761495a](https://github.com/wsdjeg/job.nvim/commit/761495af05a242b00a18b8ae926ee41c18da3645))
* **readme:** improved install instructions ([4aa2a85](https://github.com/wsdjeg/job.nvim/commit/4aa2a853df235ebc04fbe894fc8024135782b033))
* rewrite agent guide ([4df7275](https://github.com/wsdjeg/job.nvim/commit/4df727516659a28d195505a4822d8b8b34a7e060))
* tighten agent instructions with project-specific invariants ([aeb7475](https://github.com/wsdjeg/job.nvim/commit/aeb7475c851b1807a3f29fa8ad7b6aad7c43181e))
* update README to match picker.nvim style ([edfe5a9](https://github.com/wsdjeg/job.nvim/commit/edfe5a96ce9314869f5cb2998490c3cf5d3e29e4))


### Tests

* assert termination invariants instead of Windows-only exit code ([9042cea](https://github.com/wsdjeg/job.nvim/commit/9042cead011d1e96bd886930a225871296503470))
* drop platform-specific signal assumptions in timeout specs ([3f776c0](https://github.com/wsdjeg/job.nvim/commit/3f776c0503933ff48954a88605139235f5cd4ed5))
* expand suite from 33 to 127 cases covering full public API ([ac68aaa](https://github.com/wsdjeg/job.nvim/commit/ac68aaa5b4a702df17f6ca89cda2e7b2870f0a60))

## [1.6.0](https://github.com/wsdjeg/job.nvim/compare/v1.5.0...v1.6.0) (2026-04-05)


### Features

* add job.pid(id) function ([a773a87](https://github.com/wsdjeg/job.nvim/commit/a773a879fefab4281df8025c111506ce07139a0e))
* add raw option ([d558bac](https://github.com/wsdjeg/job.nvim/commit/d558bac93c195db6f463a90e2b526000bd543847))
* support timeout option ([3063e76](https://github.com/wsdjeg/job.nvim/commit/3063e7616fa3a3b48df691804292e55f3d8facbe))

## [1.5.0](https://github.com/wsdjeg/job.nvim/compare/v1.4.1...v1.5.0) (2026-02-24)


### Features

* add `job.is_running(id)` function ([b04bf21](https://github.com/wsdjeg/job.nvim/commit/b04bf21e8f8a001d9555d3894e4aa50cc8e17a04))
* add job.wait(id, timeout) function ([f15e41a](https://github.com/wsdjeg/job.nvim/commit/f15e41a40302c483decedffc3b3111b92a5f254a))


### Bug Fixes

* add function annotations ([6c2d365](https://github.com/wsdjeg/job.nvim/commit/6c2d365356af6ab75c332f5b640f85d2c3665c2f))

## [1.4.1](https://github.com/wsdjeg/job.nvim/compare/v1.4.0...v1.4.1) (2026-02-12)


### Bug Fixes

* annotations improved and code format ([9cc4553](https://github.com/wsdjeg/job.nvim/commit/9cc4553b4426aae328c1c9135a9dd7f464678f49))
* buffering was not correctly processed ([#8](https://github.com/wsdjeg/job.nvim/issues/8)) ([980fdb2](https://github.com/wsdjeg/job.nvim/commit/980fdb2db08726ae1fa4dcb99f43d90c96fdb372))
* fix buffered_data function ([e8aa319](https://github.com/wsdjeg/job.nvim/commit/e8aa31928a0389b2024dd9ad655122bbc85acae2))

## [1.4.0](https://github.com/wsdjeg/job.nvim/compare/v1.3.0...v1.4.0) (2025-12-07)


### Features

* add `opt.text` option ([377b891](https://github.com/wsdjeg/job.nvim/commit/377b8910a457dc0728d947e71b06323eac84310d))


### Bug Fixes

* remove text opt ([afe1c14](https://github.com/wsdjeg/job.nvim/commit/afe1c14407cf2355b8f5937dbd6f81eb4dcf4d12))

## [1.3.0](https://github.com/wsdjeg/job.nvim/compare/v1.2.0...v1.3.0) (2025-12-07)


### Features

* support encoding option ([5654b20](https://github.com/wsdjeg/job.nvim/commit/5654b202dc915bcfd3f4988888225f277dfd800f))

## [1.2.0](https://github.com/wsdjeg/job.nvim/compare/v1.1.0...v1.2.0) (2025-11-22)


### Features

* add luarocks support ([c638f11](https://github.com/wsdjeg/job.nvim/commit/c638f11a9e376d72168b1b2f0c9dce65b992f7de))

## [1.1.0](https://github.com/wsdjeg/job.nvim/compare/v1.0.0...v1.1.0) (2025-11-02)


### Features

* **start:** add JobOpts class ([af6acb4](https://github.com/wsdjeg/job.nvim/commit/af6acb431f9a2cecee4cd05e0594cefdced44dbd))
* **start:** check opts.cwd ([9929d8b](https://github.com/wsdjeg/job.nvim/commit/9929d8b91e9302bf21aae0252a6c8d67f477f01d))


### Bug Fixes

* fix job std_data_eof ([141c371](https://github.com/wsdjeg/job.nvim/commit/141c3717332591bb07188e5603a413216367cc0a))
* fix JobOpts fields ([1d7a6e2](https://github.com/wsdjeg/job.nvim/commit/1d7a6e21aae3040707e1c28ca2149b6a8b51e05f))
* **handle:** handle spawn error ([dbea759](https://github.com/wsdjeg/job.nvim/commit/dbea75994c13fd30761de9b4e951d5e3d6dd488c))

## 1.0.0 (2025-09-06)


### Features

* make job.stop support specific single ([29ad3c5](https://github.com/wsdjeg/job.nvim/commit/29ad3c5a8cf9a75a54ab4f9910f8979f6eefe589))


### Bug Fixes

* **cmd:** use exepath for windows ([04203b7](https://github.com/wsdjeg/job.nvim/commit/04203b732ebc8ac1a3a9c1b6b345a025f1eeb083))
* make sure opts is not nil ([81c1d8f](https://github.com/wsdjeg/job.nvim/commit/81c1d8fa31f3a4eb560ef9c75d92db3642f93409))
* skip jobid = nil ([10f7759](https://github.com/wsdjeg/job.nvim/commit/10f775971be42952453429805ac54c7f794aabe1))
