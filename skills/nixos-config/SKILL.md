---
name: nixos-config
description: 核对本项目 NixOS 主机配置与影响范围。
---

用 `make inspect` 确认主机，追踪 imports、调用方和共享模块。保留主机身份、stateVersion 和锁定版本。核对完整差异和未跟踪文件，运行相关测试。

[Symphony](../../.agents/skills/workstation-change/SKILL.md) 在请求草稿时统一检查影响范围。其他本地变更用 `make impact`。整机求值和成本预览见[受信本机验证](../deployment/SKILL.md)。

## Nix 搜包简报

核对目标平台、锁定来源和现有调用方。区分包集属性、可执行文件名和上游项目。说明查找范围、版本、依赖成本和未验证项，不为搜包刷新锁文件。
