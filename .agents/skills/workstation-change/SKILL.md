---
name: workstation-change
description: 在 nixos-workstations 的 Symphony 工作区内实施本人指定的 Issue 或返工，按主机验证并留下本地交付记录。
---

# 修改和自检

1. 核对工作区名 `GH-N`、分支 `codex/gh-N`、仓库 `fymen/nixos-workstations` 和当前基线。使用原生 `github_api` 的 GET 查询 Issue 和以该分支为 head 的全部 PR。#2、已关闭、锁定、失去 `symphony:ready` 标签或来源不明时停止。
2. 首次开发从 `master` 开始。返工仅接受同仓 Developer 的唯一开放草稿，核对本地 HEAD 与草稿 head 相同，读取 Oscar 的审查、行内意见和 PR 评论。已有关闭或合并的 PR、分支冲突或要求扩大范围时交还本人。不要重建分支。
3. 读 `skills/nixos-config/SKILL.md` 和相关模块。先运行 `make inspect`，完成最小修改后对照 `git status --short`、`git diff` 和 `make impact`。逐一检查新文件。保留主机标识、stateVersion、锁文件和发布方式。治理、运行器、权限和其他 L5 改动须另行批准。
4. 自审完整差异，核对每一项是否与目标和文件授权一致。运行相关测试、`git diff --check`。未获交付授权时手动运行 `make ci` 和受影响主机的 `make verify HOST=主机`，按实际结果说明未验证项。需要构建先运行 `make cost HOST=主机` 并核对授权。不得更新输入或放宽沙箱。
5. 重新核对本人需求、标签和版本。写入 Git 忽略的 `.local/handoff.org`，说明目标、基线、差异、自审和已执行的检查。若满足自动草稿条件，立即在本回合使用 `workstation-delivery`。如任务撤回、越界、验证不完整或有待解决的审查问题，保留现场并停止，不发交付请求。
