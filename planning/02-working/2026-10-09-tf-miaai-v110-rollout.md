# 2026-10-09 TF-MiaAI v1.10 升级(先备后切第 4 例)

状态:**已上线**(ACTIVE = 20261009-tf-miaai-v110,2026-10-09 21:48,gb10)。
正本记录:`execution/llm-profiles/20261009-tf-miaai-v110/PROFILE.md`;台账行 `tf-miaai-v110-adopted`。

## 上游核查(回答"mia tf 有没有更新 / tensorfold issue 有没有更新")

1. **配方更新**:v1.8(`33b50fd`)之后两日内发了 v1.9 / v1.9.1 / v1.10,共 58 commits,
   main = `7d42f90`(2026-10-08)。要点见 PROFILE.md 升级动机。
2. **ashhart/TensorFold issue**(johnymoo 共 2 个):
   - **#216**(streaming usage 骑 finish chunk):closed 2026-10-02 后无新动态,终态
     PR #246 / TF 0.6.3 收编(工作区既有结论不变)。
   - **#442**(EXL3 4bpw 固定 fixture mojibake,2026-10-06 提,工作区此前无记录):
     open;ashhart 两条回复认可 fixture 方法论(token id 自带 byte-fallback,排除序列化层,
     属 checkpoint 路径问题),但 **Python 引擎已冻结(#286)、Zig 引擎尚无 GLM 家族/EXL3
     reader**,承诺 GLM 移植后将其 gist 作为回归检查项——挂起等上游。
   - 附:ashhart/TensorFold 本体 2026-10-07 发 v1.0.0–v1.0.2(native Zig 引擎),
     qualified 表无 GLM,与 #442 挂起一致;配方仍钉 0.6.0 引擎,不受影响。
3. **DFlash2 许可**:v1.10 README 明确 drafter 为 **CC BY-NC-ND 4.0(非商业)**;
   用户确认对本部署无影响。规避路径 `DRAFTER=mtp`(decode −5~10%)。

## 关键判断:上游头号卖点对本部署不成立

issue #91(默认采样比 greedy 慢 3x,v1.9 默认开 NUCLEUS_UNION 修复):在现网 v18 上
直接探针(同 prompt,`/health` decode_seconds 差值计量):greedy 40.4 vs 默认采样
43.4 tok/s——**慢路径不存在**(DFlash2+copy 起草把每轮一次的采样 draw 摊薄)。
因此 NUCLEUS_UNION=1 仅作上游默认对齐(compose 不走 config.sh,tf-rank.env 显式补),
不构成升级动机;真正动机是 0085/0086 长上下文 + kept-state 治理。

## 验证套件结果(摘要,全表见 PROFILE.md)

新增两个测试项(v18 切换前现网采集基线,同口径对比):

- **decode 35k**(35,020-token prompt 报数 1-200,greedy):v18 82.2 冷/76.4 暖 →
  v110 **107.9/107.7 tok/s(+31%/+41%)**——0085 收益在本机确认。
- **decode 采样**(temp1/top_p.95):v18 62.8-62.9 → v110 62.3-62.7,持平。
- 35k 冷 prefill TTFT 24.6→17.4s(−29%,0086)。
- 其余全持平或同款已知非回归(A3/P2);cc4 prose 噪声大,列为观察项。
- 双 rank 0 fatal/NCCL/OOM;compose 起 296s;smoke OK。

## 新增测试项实现备忘

- `bench_decode_sampled.py` / `bench_decode_35k.py`:由 `bench_decode.py` 派生
  (前者改 temp 1/top_p 0.95;后者 prompt 换 35k filler + 尾部"报数 1 到 200"保证 256 token
  生成长度——注意 main() 的 `--prompt` 默认短路 `prompt or LONG_PROMPT`,必须改 269 行的
  prompt 选择而非仅 stream_bench 默认值,首版踩过此坑)。
- 套件驱动:`run-battery-v110.sh`(在 v18 版基础上追加两个测试项;v18 版的 decode-c1 缺 `--phase`
  会 argparse 报错,v110 版已显式)。

## 回滚

`bash ~/project/LLM/profiles/20261006-tf-miaai-v18/active-profile.sh`
(v18 停止列表已插入 v110 compose-down,双向对偶;镜像/权重/checkout 原样保留)。
