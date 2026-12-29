# 排错决策树 / FAQ（服务起不来先看这里）

## 7 步排查顺序（每步只读，先证据后动手）

```
① 容器活着吗？
   docker ps -a --filter name=mindie-llm
   ├─ Exited / 重启循环 → ②
   └─ Up → ④
② 容器内 daemon 日志说了什么？（不是 docker logs！）
   docker exec mindie-llm tail -50 /root/mindie.log
   ├─ "Failed to set process group. errno is 1" → entrypoint 改成 nohup+wait (P07)
   ├─ "Check Owner permission failed ... required 640" → chmod 640 config (P05)
   ├─ 安全校验/权限 → 模型目录 chmod -R 750 (P05)
   ├─ 量化/加载错误 → config.json quantize=w8a8s / torch_dtype=float16 (P04)
   └─ 啥都没有（日志空）→ daemon 可能没起：查 entrypoint 是否 source 了 set_env / 是否 cd mindie-service (P06)
③ 容器一直起不来且日志看不出 → 手动进容器复现：
   docker run --rm -it <与生产相同设备/挂载> <image> bash
   → 跑 02-deployment/scripts/probes/npu-probe-L0-L3.sh
   ├─ L2/L3 超时 → 驱动/固件问题（见 06 文档：25.5.1+7.8.0.6.201）
   └─ L0 都不行 → npu-smi / 设备节点 / 容器 device 参数
④ 端口通吗？
   curl -s --max-time 5 http://127.0.0.1:8000/v1/models
   ├─ 无响应 → ss -tlnp | grep 8000；看启动是否成功（等 "Daemon start success!" 需 ~60–90s）
   └─ 有响应 → ⑤
⑤ 请求本身有问题吗？
   ├─ HTTP 424 → 输入 >7168 token（报错不截断）→ 缩 prompt (P12)
   ├─ 全是 <think> → /no_think 放 user 末尾 (P13)
   └─ 正常 → ⑥
⑥ 资源对吗？
   npu-smi info → 目标卡显存 ~17.4GB/21.5GB、另一卡应空闲（别占错卡）
   docker inspect → 挂载的 config/模型/entrypoint 是你要的那份吗？
⑦ 还是不行 → 对比 07-error-quick-reference.md 搜日志关键词；仍无解做最小复现（新容器+官方默认配置）。
```

## FAQ

**Q: `npu-smi` 正常但一用 NPU 就卡死？**
A: 几乎肯定是驱动/固件（P01）。别听“容器 privileged 不够”“改 GRUB”这些，先跑分层探针 + `dmesg | grep -i 'VPD\|AER'`。

**Q: 为什么不用 sudo 777 赋权，还是报权限？**
A: MindIE 安全校验要求模型目录恰好 750、config 恰好 640——**777 反而不行**。

**Q: 服务重启后多久可用？**
A: `docker restart` ~60–90s；整机 reboot 开机后 60–90s。日志出现 `Daemon start success!` 为准。

**Q: 怎么确认不是占了另一张卡？**
A: `npu-smi info` 看设备节点/显存；容器 `--device=/dev/davinci0` 与 config `npuDeviceIds:[[0]]`。另一张卡（如 `/dev/davinci2`）不挂。

**Q: 为什么显存一直 17.4GB 不随请求变？**
A: `npuMemSize: -1` 启动时就把 KV 池预分配好（空闲=推理中恒定）。这是正常现象。

**Q: 监控里调用次数每次重启清零？**
A: 官方 `*_total` 是进程内 Counter，重启归零是 Prometheus 语义；历史累计由监控侧负责。要开官方指标：入口脚本加 `export MIES_SERVICE_MONITOR_MODE=1`（只绑 127.0.0.2:1027，宿主机本地读）。

**Q: 权重为什么不是 8GB 而是 11.87GB？**
A: W8A8S 只量化了部分层（`down_proj`、embedding、lm_head 保留 BF16），详见 `11-quantization-accuracy.md`。
