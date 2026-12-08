# 去开屏广告（roothide 插件）

拦截六个 App 的启动开屏广告。工程是 Apelin 的 workspace，用自带的
`apelin/build.sh` 构建，不走 Apelin 的构建描述。

## 构建

```sh
apelin_project_build            # debug，产物是 .deb，交给 apelin_package_install
```

- `apelin/build.sh` 用 PATH 里的 clang 编译 `Sources/*.m`，arm64e（roothide）或
  arm64+arm64e（rootless），链接 `Support/lib/libsubstrate.tbd`（ElleKit 的
  libsubstrate 桩，install-name 是 `@loader_path/.jbroot/usr/lib/libsubstrate.dylib`）。
- 包标识、版本、作者写死在脚本顶部（`PKG_ID` / `VERSION` / `AUTHOR`）。
- 装出来的 dylib 在 `<jbroot>/Library/MobileSubstrate/DynamicLibraries/NoSplashAd.dylib`，
  过滤器 `Resources/NoSplashAd.plist` 随包安装成 `NoSplashAd.plist`。

## 代码要点

- `Sources/Tweak.m` 一个文件：hook 工具、各 App 的拦截、探查。
- **不要用 `objc_getClassList` 或 `objc_getClass`**：它们会把类 realized 一遍，
  钉钉（`com.laiwang.DingTalk`）里有 Swift 类元数据是坏的（`DTImagePlaygroundConcept`
  一族），一 realize 就在 `swift_getSingletonMetadata` 里跳 0x0，App 直接闪退。
  插件里一律用 `objc_lookUpClass`（只查表）和 `class_copyMethodList`（只读）。
- hook 用 `MSHookMessageEx`，替身都叫 `Apelin*`，别用 `method_exchangeImplementations`。
- 每个 App 分成 `ApelinBlock<App>()`，按 bundle id 调用；类或方法不存在只记一行，不中断。

## 在这台设备上验证

1. `apelin_package_install` 安装后，App 必须**重新启动**进程才会加载新 dylib：
   `icli button home` → `icli app kill <bundle> --force` → `icli app launch <bundle>`。
   有的 App（钉钉）在后台有保活，不回主屏就 kill 不掉。
2. hook 安装结果：`sed -n '/# HOOKS/,$p' <App容器>/Documents/apelin-probe.txt`。
   要开探查，先在 App 的 `Documents` 里放一个空文件 `apelin-probe.on`。
3. 拦截记录：`<App容器>/tmp/apelin-blocked.log`（每次启动会被 App 自己清掉，
   写不进 tmp 时以探查报告里的 `# HOOKS` 为准）。
4. 崩溃看 `apelin_crash_list`，插件自己的栈符号是 `ProbeReport` / `ApelinHook` 等。

## 已知情况

- `com.17zuoye.homework`（一起作业）在 `~/Library/RootHide/RootHideConfig.plist`
  的 `appconfig` 里被设为隐藏越狱，启动时不注入任何插件。要让它生效，得在
  RootHide 管理器里对这个 App 关掉隐藏越狱。
- 开屏广告是按频次下发的，不是每次启动都有，验证时可能要多开几次。
- 钉钉闪退不是越狱检测：不注入本插件时钉钉正常启动（已对比验证）。
