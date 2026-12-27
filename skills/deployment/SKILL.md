---
name: deployment
description: 部署前只读验证。
---

仅在受信本机核对候选。按 [README](../../README.org) 确认来源、影响主机和既有发布方式。逐台运行 `make verify HOST=<主机>` 和 `make cost HOST=<主机>`。分开报告求值、成本、实际构建与运行状态。

Symphony 工作区只记录待核实项。按 [ADR 0002](../../docs/decisions/0002-local-candidates.org) 保留原生产源，不激活、切换、远程写入、重启或上传闭包。
