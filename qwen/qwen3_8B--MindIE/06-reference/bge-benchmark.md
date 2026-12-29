# BGE 向量服务基准：同一个 CPU 模型，两个镜像差 7 倍

## 背景

BGE 向量化纯 CPU（`bge-large-zh-v1.5`，1024 维，`bge-serve.py` 用 torch+transformers 做 CLS pooling + L2 归一化）。
同一份脚本/同一个模型文件，放在 **MindIE 镜像** vs **vLLM-Ascend 镜像** 里跑，性能差 6~7 倍。

## 测法

- 单句：一条 18 字中文问题 ×5 轮均值
- batch16：16 条 ×60 字 ×1 轮
- 每组 warmup，8/16/48 线程各测
- 数据：`06-reference/results/bge-bench-matrix.csv`

## 结果

| 镜像 | 线程 | 单句(ms) | batch16(ms) | batch16 单价(s/条) |
|---|---|---|---|---|
| MindIE | 8  | 5866.7 | 7796.5 | 0.49 |
| MindIE | 16 | 6261.3 | 7963.4 | 0.50 |
| MindIE | 48 | 6013.2 | 7279.1 | 0.45 |
| vLLM   | 8  | **875.9** | 33916.3 | 2.12 |
| vLLM   | 16 | 931.2 | 34799.0 | 2.17 |
| vLLM   | 48 | 901.7 | 33436.2 | 2.09 |

生产实测（vLLM 镜像 bge-embed @ 16 线程）：单句 **796ms**。

## 结论

1. **线程数 8/16/48 几乎无影响**（±5%），不是调优杠杆。机器 NUMA：4 节点 ×24 核。
2. **MindIE 镜像 = 门票制**：torch 是 torch_npu 联编构建，CPU 前向有 ~6s 固定开销，之后计算白送 → 单句 6s，batch16 只比单句慢 30%。
3. **vLLM 镜像 = 计量制**：standard torch CPU 构建，单句 0.9s，但 batch16 线性/超线性变慢（计算量 + padding 效应）。
4. **选型**：
   - 在线查询（人等着回答）→ **vLLM 镜像**（0.9s/句）
   - 离线建库（批量）→ **MindIE 镜像**（0.49s/条）；且切片 ≤400 字把 attention O(L²) 降下来。
5. **语义验收方法**：bge-large-zh 是纯中文模型——用中文同义句（应 >0.85）+ 无关句（<0.4）对照；**中英对照不适用**（实测 0.29 不是故障）。实测通过值 0.912 / 0.186。

## 部署要点

- 纯 CPU 容器不挂 `--device`，但 **要挂 driver 库**：`-v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro` + `LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:$LD_LIBRARY_PATH`（MindIE 镜像的 torch 需要 `libascend_hal.so`；vLLM 镜像一般不需要，但统一挂更稳）。
- 设 `TORCH_DEVICE_BACKEND_AUTOLOAD=0` 可避免无 NPU 设备时的 torch_npu 自动加载报错（针对带 torch_npu 的镜像）。
- `bge-serve.py` 参数：`--model <dir> --port 8001 --threads 16`（`--max-len 512` 截断，切片建议 ≤400 字）。
