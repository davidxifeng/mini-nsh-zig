# Native Shell 导入检查

参考源码为 Native Shell `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`。在本仓库根目录重新构建后，可用以下命令更新本页。

```sh
mise exec -- zig build
mise exec -- python3 scripts/upstream_imports.py --root ../native-shell --markdown docs/UPSTREAM_IMPORTS.md
```

## 公开名称

`nsh/base` 和绘图组件以 nsh-base 固定的组件列表为准。`nsh/desktop` 包含手写导出、`Application` 和 `DesktopFiles` 的平铺函数。单列的 `Application` 只枚举无窗口 JS 对象上可调用的自有成员。标准模块只检查能否用模块名直接导入。各行与下方用例有重叠。

| 接口 | 已找到 | 参考数 | 缺失名称 |
| --- | ---: | ---: | --- |
| nsh/base | 80 | 80 | 无 |
| nsh/base/plot | 17 | 17 | 无 |
| nsh/desktop | 16 | 16 | 无 |
| Application | 8 | 8 | 无 |
| 标准模块 | 11 | 11 | 无 |

## 按用例检查链接

按上游脚本中的 `tap id:case-…` 去重，保留各自的原始清单，逐个运行 `--check-imports`。只有 `macos` 和 `desktop` 明确面向 macOS，共享用例也可能导入其他平台的接口。链接成功只说明名称能解析。另见[类型对照](PUBLIC_CONTRACTS.md)和[行为回放](MACOS_PORTING.md#m4-results)。权限、原生呈现和性能需要单独验证。

| 用例组 | 链接成功 | 失败 | 总数 |
| --- | ---: | ---: | ---: |
| macos | 17 | 0 | 17 |
| desktop | 10 | 0 | 10 |
| base | 105 | 0 | 105 |
| core | 31 | 0 | 31 |
| events | 13 | 0 | 13 |
| layout | 9 | 0 | 9 |
| modules | 27 | 0 | 27 |
| paint | 20 | 0 | 20 |
| props | 24 | 0 | 24 |
| 合计 | 256 | 0 | 256 |

按模块名和导出名去重后，共缺 0 项。多个用例可能依赖同一个导出，同一用例也可能缺少多项。模块、资源或语法错误可能阻断后续诊断。
