# 权重 `config.json` 必打补丁（MindIE + 310P）

模型权重目录下的 `config.json`（不是服务配置）需要两处：

```json
{
  "torch_dtype": "float16",   // 310P 不支持 bf16（否则报错 DT_BF16 not support）
  "quantize": "w8a8s"         // MindIE 硬要求：没有该字段不认量化权重
}
```

另：模型目录权限必须 `chmod -R 750 <MODEL_DIR>`（777 都不行）。

## 服务配置（02-deployment/configs/mindie-config-8000.template.json）

相对 MindIE 镜像默认值，只改下列字段（完整文件见模板）：
- `ipAddress: 0.0.0.0` + `allowAllZeroIpListening: true`
- `port: 8000`、`httpsEnabled: false`
- `npuDeviceIds: [[0]]`（逻辑设备序 0 = /dev/davinci0）
- `modelName: Qwen3-8B`、`modelWeightPath: <MODEL_DIR>`
- `worldSize: 1`
- `maxSeqLen: 8192`、`maxInputTokenLen: 7168`、`maxIterTimes: 1024`
- 其余保持镜像默认；`npuMemSize: -1`（自动分配显存+KV 池）
- 外挂文件权限必须 640（bind-mount 继承宿主机权限）
