# 证据

2026-11-28 在隔离环境完成三组实测：SIGKILL 前后 WAL 均完整；
丢 ACK 后重启未产生第二次投递；探针 TTL 过期后覆盖被撤回。
原始回执见 docs/receipts/run-20261128.json，绑定提交 8f3e21a。
