// SPDX-License-Identifier: MIT
// 去开屏广告 —— 拦截六个 App 的启动开屏广告，roothide。
//
//   com.gdmobile.gmcchh     中国移动广东    MIGU 启动屏广告（MIGUBootScreenAd）
//   com.jiaxiao.driveAPP    驾校一点通      美数聚合 + 穿山甲/快手等开屏
//   com.BlackBee.Xlife      Xlife         自研启动视频广告页
//   ctrip.com               携程旅行       TripMobAdSplash / CTAdSdkSplashViewManager
//   com.17zuoye.homework    一起作业       自研 LaunchAD + 穿山甲/ADJg 开屏
//   com.laiwang.DingTalk    钉钉           DTSplashAdsManager
//
// 探查：App 自己的 Documents 里放 apelin-probe.on 时，把与开屏相关的类及其
// 方法导出到同目录 apelin-probe.txt，用来对付版本更新。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <substrate.h>

#ifndef APELIN_PACKAGE_ID
#define APELIN_PACKAGE_ID "local.apelin.no-splash-ad"
#endif
#ifndef APELIN_BUILD_ID
#define APELIN_BUILD_ID "unknown"
#endif

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "tweak");
    });
    return log;
}

#pragma mark - 记录（写在 App 自己的 tmp 里，方便在设备上核对）

static void ApelinAppendLog(NSString *name, NSString *line) {
    static NSMutableDictionary<NSString *, NSNumber *> *counts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        counts = [NSMutableDictionary dictionary];
    });
    @synchronized (counts) {
        NSNumber *n = counts[name] ?: @0;
        if (n.integerValue > 400) {
            return;
        }
        counts[name] = @(n.integerValue + 1);
    }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    FILE *file = fopen(path.UTF8String ?: "", "a");
    if (file == NULL) {
        return;
    }
    fputs(line.UTF8String ?: "", file);
    fclose(file);
}

// 一次拦截，同一方法只记一次。
static void ApelinNoteBlocked(const char *className, const char *selectorName) {
    static NSMutableSet<NSString *> *seen;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        seen = [NSMutableSet set];
    });
    NSString *key = [NSString stringWithFormat:@"-[%s %s]", className ?: "?", selectorName ?: "?"];
    @synchronized (seen) {
        if ([seen containsObject:key]) {
            return;
        }
        [seen addObject:key];
    }
    ApelinAppendLog(@"apelin-blocked.log",
                    [NSString stringWithFormat:@"%@ %@\n", key, [NSDate date]]);
}

#pragma mark - hook 工具

// 返回 NO / nil 的替身，用于各种 "该不该显示广告" 的判断。
static BOOL ApelinReturnNo(id self, SEL _cmd) {
    ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
    return NO;
}

// 什么都不做的替身，用于 "把广告显示出来/加载广告" 这类动作。
static void ApelinDoNothing(id self, SEL _cmd) {
    ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
}

// 取一个类；只查表不初始化，避免像 objc_getClassList 那样把整个进程的类都
// realize 一遍（钉钉里有 Swift 类元数据是坏的，realize 就崩）。
static Class ApelinClass(const char *name) {
    return objc_lookUpClass(name);
}

// hook 安装记录，既写文件也会出现在探查报告里（有些 App 的 tmp 会被自己清理）。
static NSMutableArray<NSString *> *ApelinHookLines(void) {
    static NSMutableArray<NSString *> *lines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lines = [NSMutableArray array];
    });
    return lines;
}

static void ApelinHook(const char *className, const char *selectorName, IMP replacement) {
    Class cls = ApelinClass(className);
    NSString *line = nil;
    if (cls == Nil) {
        line = [NSString stringWithFormat:@"MISSING CLASS %s", className];
    } else {
        SEL selector = sel_registerName(selectorName);
        Method method = class_getInstanceMethod(cls, selector);
        if (method == NULL) {
            line = [NSString stringWithFormat:@"MISSING SEL -[%s %s]", className, selectorName];
        } else {
            MSHookMessageEx(cls, selector, replacement, NULL);
            line = [NSString stringWithFormat:@"HOOK -[%s %s]", className, selectorName];
            os_log(TweakLog(), "hooked -[%{public}s %{public}s]", className, selectorName);
        }
    }
    NSMutableArray<NSString *> *lines = ApelinHookLines();
    @synchronized (lines) {
        [lines addObject:line];
    }
    ApelinAppendLog(@"apelin-hooks.log", [line stringByAppendingString:@"\n"]);
}

#pragma mark - 需要补回调的替身

// -[... fetchSplashAdsWithCompletionHandler:] 的替身：直接带着 nil 回调，
// 免得调用方一直等结果。
static void ApelinFetchEmpty(id self, SEL _cmd, id completion) {
    ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
    if (completion != nil) {
        void (^handler)(id) = completion;
        handler(nil);
    }
}

// -[... loadAndDisplay...actionBlock:] 的替身：只补回调，不显示广告。
static void ApelinLoadSkipWithBlock(id self, SEL _cmd, id unused, id block) {
    ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
    if (block != nil) {
        void (^completion)(void) = block;
        completion();
    }
}

#pragma mark - 各 App 的拦截

static void ApelinBlockChinaMobile(void) {
    ApelinHook("MIGUBootScreenAd", "isNecessaryToRequestServery", (IMP)ApelinReturnNo);
    ApelinHook("MIGUBootScreenAd", "loadAd:", (IMP)ApelinDoNothing);
}

static void ApelinBlockDriver(void) {
    // 美数聚合层的开屏加载器与各平台适配器。
    ApelinHook("MSSplashAdLoaderManager", "adLoadQueueNeedLoad", (IMP)ApelinReturnNo);
    ApelinHook("MSSplashAdLoaderManager", "loadPlatformAd", (IMP)ApelinDoNothing);
    ApelinHook("MSSplashAdLoaderManager", "msSplashPlatformAdPresent:", (IMP)ApelinDoNothing);
    ApelinHook("SplashAdapter", "isReadyForShow", (IMP)ApelinReturnNo);
    ApelinHook("SplashAdapter", "showAdWithController:window:withBottomView:withTopView:skipView:",
               (IMP)ApelinDoNothing);
}

static void ApelinBlockCtrip(void) {
    ApelinHook("TripMobAdSplash", "tripmob_splshCanShow", (IMP)ApelinReturnNo);
    ApelinHook("TripMobAdSplash", "showTripMobSplash", (IMP)ApelinDoNothing);
    ApelinHook("TripMobAdSplash", "loadAndDisplayWithContainer:impId:showCPM:fromVC:delegate:",
               (IMP)ApelinDoNothing);

    ApelinHook("CTAdSdkSplashViewManager", "adSplashNeedPreLoad", (IMP)ApelinReturnNo);
    ApelinHook("CTAdSdkSplashViewManager", "sdkSplashOnShow", (IMP)ApelinReturnNo);
    ApelinHook("CTAdSdkSplashViewManager", "splashNeedShowAlpha", (IMP)ApelinReturnNo);
    ApelinHook("CTAdSdkSplashViewManager", "loadSplashIfNeed:", (IMP)ApelinDoNothing);
    ApelinHook("CTAdSdkSplashViewManager",
               "loadAndDisplayWithKeyWindow:impId:logoImage:bottomLogoImage:showCPM:fromVC:actionBlock:",
               (IMP)ApelinDoNothing);
}

static void ApelinBlockHomework(void) {
    // 自研开屏广告。
    ApelinHook("LaunchAD", "displayLaunchAD", (IMP)ApelinDoNothing);
    ApelinHook("LaunchAD", "isNeedAutoStartAdvert", (IMP)ApelinReturnNo);
    ApelinHook("LaunchAD", "batchRequestStartAd", (IMP)ApelinDoNothing);

    // 穿山甲开屏。
    ApelinHook("BUSplashAd", "loadAdData", (IMP)ApelinDoNothing);
    ApelinHook("BUSplashAdView", "loadAdData", (IMP)ApelinDoNothing);
}

static void ApelinBlockDingTalk(void) {
    ApelinHook("DTSplashAdsManager", "shouldRequestAds", (IMP)ApelinReturnNo);
    ApelinHook("DTSplashAdsManager", "shouldShowAds:unavailableReason:", (IMP)ApelinReturnNo);
    ApelinHook("DTSplashAdsManager", "isSplashAdShowing", (IMP)ApelinReturnNo);
    ApelinHook("DTSplashAdsManager", "showSplashAdView:", (IMP)ApelinDoNothing);
    ApelinHook("DTSplashAdsManager", "fetchSplashAdsWithCompletionHandler:", (IMP)ApelinFetchEmpty);
}

// Xlife 的开屏是一个自研广告页 PagesPublicitairesViewController（启动视频 +
// 跳过按钮）。它由启动流程弹出，直接拦掉 presentation 比让页面出现再关掉干净。
static void (*ApelinOriginalPresent)(id, SEL, UIViewController *, BOOL, id);
static void (*ApelinOriginalPush)(id, SEL, UIViewController *, BOOL);

static BOOL ApelinIsStartAdPage(id controller) {
    if (controller == nil) {
        return NO;
    }
    NSString *name = NSStringFromClass([controller class]);
    return [name isEqualToString:@"PagesPublicitairesViewController"];
}

static void ApelinHookedPresent(id self, SEL _cmd, UIViewController *controller, BOOL animated, id completion) {
    if (ApelinIsStartAdPage(controller)) {
        ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
        if (completion != nil) {
            void (^done)(void) = completion;
            done();
        }
        return;
    }
    if (ApelinOriginalPresent != NULL) {
        ApelinOriginalPresent(self, _cmd, controller, animated, completion);
    }
}

static void ApelinHookedPush(id self, SEL _cmd, UIViewController *controller, BOOL animated) {
    if (ApelinIsStartAdPage(controller)) {
        ApelinNoteBlocked(object_getClassName(self), sel_getName(_cmd));
        return;
    }
    if (ApelinOriginalPush != NULL) {
        ApelinOriginalPush(self, _cmd, controller, animated);
    }
}

static void ApelinBlockXlife(void) {
    MSHookMessageEx([UIViewController class],
                    @selector(presentViewController:animated:completion:),
                    (IMP)ApelinHookedPresent,
                    (IMP *)&ApelinOriginalPresent);
    MSHookMessageEx([UINavigationController class],
                    @selector(pushViewController:animated:),
                    (IMP)ApelinHookedPush,
                    (IMP *)&ApelinOriginalPush);
    ApelinAppendLog(@"apelin-hooks.log", @"HOOK -[UIViewController presentViewController:…]\n");
}

static void ApelinInstallHooks(void) {
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    os_log(TweakLog(), "installing hooks for %{public}s", bundle.UTF8String ?: "?");
    ApelinAppendLog(@"apelin-hooks.log",
                    [NSString stringWithFormat:@"# %@ %@\n", bundle, [NSDate date]]);

    if ([bundle isEqualToString:@"com.gdmobile.gmcchh"]) {
        ApelinBlockChinaMobile();
    } else if ([bundle isEqualToString:@"com.jiaxiao.driveAPP"]) {
        ApelinBlockDriver();
    } else if ([bundle isEqualToString:@"com.BlackBee.Xlife"]) {
        ApelinBlockXlife();
    } else if ([bundle isEqualToString:@"ctrip.com"]) {
        ApelinBlockCtrip();
    } else if ([bundle isEqualToString:@"com.17zuoye.homework"]) {
        ApelinBlockHomework();
    } else if ([bundle isEqualToString:@"com.laiwang.DingTalk"]) {
        ApelinBlockDingTalk();
    }
}

#pragma mark - 探查

static NSRegularExpression *ProbeRegex(NSString *pattern) {
    return [NSRegularExpression regularExpressionWithPattern:pattern
                                                    options:NSRegularExpressionCaseInsensitive
                                                      error:NULL];
}

static BOOL ProbeMatches(NSRegularExpression *regex, NSString *text) {
    if (regex == nil || text.length == 0) {
        return NO;
    }
    return [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

// 类名：开屏广告一般叫 splash / bootAd / launchAd / openScreen，或广告管理器。
static NSString *const kProbeClassPattern =
    @"splash|bootad|bootscreen|openscreen|launchad|lingxi|fullscreenad|advert|admanager|adsmanager|adcontroller|adviewmanager";

static void ProbeCollectClass(NSString *name,
                              NSMutableString *out,
                              NSRegularExpression *classRegex,
                              BOOL forceDump,
                              NSUInteger *budget) {
    if (name.length == 0 || [name hasPrefix:@"_Tt"] || [name hasPrefix:@"$s"]) {
        return;  // Swift 类一律不碰。
    }
    // 默认只按名字筛。读方法表有可能让类进入已实例化状态，钉钉里个别类的
    // 元数据是坏的，碰一下就 SIGSEGV，所以尽量少碰。
    if (!forceDump && !ProbeMatches(classRegex, name)) {
        return;
    }
    Class cls = ApelinClass(name.UTF8String);
    if (cls == Nil) {
        return;
    }
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    if (methods == NULL) {
        return;
    }
    NSMutableString *methodText = [NSMutableString stringWithCapacity:256];
    for (unsigned int j = 0; j < count; j++) {
        NSString *sel = NSStringFromSelector(method_getName(methods[j]));
        const char *types = method_getTypeEncoding(methods[j]);
        [methodText appendFormat:@"    - %@  %s\n", sel, types ?: "?"];
    }
    free(methods);
    [out appendFormat:@"\nCLASS %@\n%@", name, methodText];
    *budget = methodText.length < *budget ? *budget - methodText.length : 0;
}

// 这几个 App 的广告在自家代码里，类名不一定带 splash，需要整个 App 镜像导出。
// 只有类不多的 App 才这么做：读方法表本身有风险。
static BOOL ProbeWantsWholeAppImage(NSString *bundle) {
    return [bundle isEqualToString:@"com.BlackBee.Xlife"] ||
           [bundle isEqualToString:@"com.17zuoye.homework"];
}

static NSString *ProbeReport(void) {
    NSMutableString *out = [NSMutableString stringWithCapacity:(1 << 20)];
    NSBundle *mainBundle = [NSBundle mainBundle];
    NSString *bundle = mainBundle.bundleIdentifier ?: @"?";
    const char *progname = getprogname();
    [out appendFormat:@"# bundle=%@ exe=%s\n", bundle, progname ?: "?"];

    NSRegularExpression *classRegex = ProbeRegex(kProbeClassPattern);
    BOOL wholeApp = ProbeWantsWholeAppImage(bundle);
    NSString *appPath = [mainBundle bundlePath];

    // 只按镜像读类名（objc_copyClassNamesForImage 不会初始化类），不用
    // objc_getClassList / objc_getClass：它们会 realizeAllClasses 或 realize
    // 单个类，钉钉在那一步会 SIGSEGV。取到名字后用 objc_lookUpClass。
    NSMutableArray<NSString *> *appClasses = [NSMutableArray arrayWithCapacity:1024];
    NSMutableArray<NSString *> *otherClasses = [NSMutableArray arrayWithCapacity:4096];
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t i = 0; i < imageCount; i++) {
        const char *image = _dyld_get_image_name(i);
        if (image == NULL) {
            continue;
        }
        unsigned int count = 0;
        const char **classNames = objc_copyClassNamesForImage(image, &count);
        if (classNames == NULL) {
            continue;
        }
        NSString *imagePath = [NSString stringWithUTF8String:image];
        BOOL inApp = appPath != nil && imagePath != nil && [imagePath hasPrefix:appPath];
        [out appendFormat:@"\nIMAGE %s : %u classes%s\n",
                          image, count, inApp ? " (app)" : ""];
        for (unsigned int j = 0; j < count; j++) {
            if (classNames[j] == NULL) {
                continue;
            }
            NSString *name = [NSString stringWithUTF8String:classNames[j]];
            if (name.length == 0) {
                continue;
            }
            [(inApp ? appClasses : otherClasses) addObject:name];
        }
        free(classNames);
    }

    NSUInteger budget = 8 << 20;
    for (NSString *name in otherClasses) {
        if (budget == 0) {
            break;
        }
        @autoreleasepool {
            ProbeCollectClass(name, out, classRegex, NO, &budget);
        }
    }
    for (NSString *name in appClasses) {
        if (budget == 0) {
            break;
        }
        @autoreleasepool {
            ProbeCollectClass(name, out, classRegex, wholeApp, &budget);
        }
    }
    [out appendFormat:@"\n# END images=%u app=%lu other=%lu\n",
                      imageCount,
                      (unsigned long)appClasses.count,
                      (unsigned long)otherClasses.count];

    NSMutableArray<NSString *> *lines = ApelinHookLines();
    @synchronized (lines) {
        [out appendFormat:@"\n# HOOKS (%lu)\n", (unsigned long)lines.count];
        for (NSString *line in lines) {
            [out appendFormat:@"%s\n", line.UTF8String ?: "?"];
        }
    }
    return out;
}

static void ProbeWriteAtomically(NSString *text, NSString *path) {
    NSError *error = nil;
    if (![text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        os_log(TweakLog(), "probe write failed: %{public}s", error.localizedDescription.UTF8String ?: "?");
    }
}

static void ProbeRunIfRequested(void) {
    NSString *documents = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *flag = [documents stringByAppendingPathComponent:@"apelin-probe.on"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:flag]) {
        return;
    }
    NSString *tmp = NSTemporaryDirectory();
    ProbeWriteAtomically([NSString stringWithFormat:@"start %@ home=%@\n", [NSDate date], NSHomeDirectory()],
                         [tmp stringByAppendingPathComponent:@"apelin-probe-start.txt"]);
    NSString *report = ProbeReport();
    ProbeWriteAtomically(report, [documents stringByAppendingPathComponent:@"apelin-probe.txt"]);
    ProbeWriteAtomically(report, [tmp stringByAppendingPathComponent:@"apelin-probe.txt"]);
    os_log(TweakLog(), "probe written %{public}lu bytes", (unsigned long)report.length);
}

#pragma mark - 入口

__attribute__((constructor)) static void TweakInitialize(void) {
    // Apelin 的 confirm_loaded 认这一行，别删。
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname() ?: "?");

    ApelinInstallHooks();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            ProbeRunIfRequested();
        }
    });
}
