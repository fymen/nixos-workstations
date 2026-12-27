---
name: workstation-delivery
description: 在 Symphony 开发回合的最后一步，针对本人明确授权的工作站文件执行验证并请求隔离 Developer 交付唯一的无部署草稿。
---

# 在当前工作流交付

- 用只读 `github_api` 复查原工单与同分支 PR。工单必须由 Oscar 本人创建并最后挂上 `symphony:ready`。“允许自动交付的文件”未填时只交付普通 NixOS 配置。填写后逐行核对完整差异，包括返工继承的文件。歧义、超范围、暂停、已修改的工单或已有非草稿 PR 都应停止。标签本身不授权。
- `README.org` 必须列明。工单不能放宽已安装的路径策略。返工仅更新同一工单的 Developer 草稿，按 Oscar 的意见修订。自审通过并保存本地记录后，以 `workstation-submit --draft` 作为最后一条命令。它执行 `make ci` 和 `make impact`，再为当前差异生成请求。命令失败时记录原因，不手写请求、不修改 Git 元数据、不换凭证重试。
- 命令成功只能报告“已请求交付”。安装的钩子会保存工作区并转交请求。隔离的 Developer 在干净检出中复验，提交、推送并回读唯一的草稿。以 `.local/draft.receipt` 中的 PR 链接、提交及 GitHub 实际状态确认交付。缺少回执时先核对远端，禁止重复开 PR。
- 不自行推送、转待审、审批、合并、改保护或部署。只由 Oscar 本人最终审查与手动合并。
