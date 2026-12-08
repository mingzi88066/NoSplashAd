// SPDX-License-Identifier: MIT
// 去开屏广告 —— 面向六个 App 的启动广告拦截，roothide。
//
// 第一阶段：探查。每个 App 的开屏广告实现各不相同，先把与开屏相关的类和
// 方法导出成文件，再按真实类名写 hook。探查由 App 自己的 Documents 里的
// 开关文件 apelin-probe.on 打开，导出到同目录的 apelin-probe.txt。
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>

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
// 方法名：即使类名无关，只要带这些字眼也值得看。
static NSString *const kProbeMethodPattern =
    @"splash|bootad|bootscreen|openscreen|launchad|lingxi|showad|requestad|loadad|isopenad|openscreenad|shouldshowad|showboot";

static NSString *ProbeReport(void) {
    NSMutableString *out = [NSMutableString stringWithCapacity:(1 << 20)];
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
    const char *progname = getprogname();
    [out appendFormat:@"# bundle=%@ exe=%s\n", bundle, progname ?: "?"];

    NSRegularExpression *classRegex = ProbeRegex(kProbeClassPattern);
    NSRegularExpression *methodRegex = ProbeRegex(kProbeMethodPattern);

    int total = objc_getClassList(NULL, 0);
    if (total <= 0) {
        [out appendString:@"# no classes\n"];
        return out;
    }
    Class *all = (Class *)calloc((size_t)total, sizeof(Class));
    if (all == NULL) {
        return out;
    }
    total = objc_getClassList(all, total);

    NSMutableSet<NSString *> *seen = [NSMutableSet setWithCapacity:(NSUInteger)total];
    NSUInteger budget = 8 << 20;
    for (int i = 0; i < total && budget > 0; i++) {
        Class cls = all[i];
        if (cls == Nil) {
            continue;
        }
        NSString *name = [NSString stringWithUTF8String:class_getName(cls)];
        if (name.length == 0 || [seen containsObject:name]) {
            continue;
        }
        [seen addObject:name];

        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        NSMutableString *methodText = [NSMutableString stringWithCapacity:256];
        BOOL methodHit = NO;
        for (unsigned int j = 0; j < count; j++) {
            NSString *sel = NSStringFromSelector(method_getName(methods[j]));
            const char *types = method_getTypeEncoding(methods[j]);
            if (!methodHit && ProbeMatches(methodRegex, sel)) {
                methodHit = YES;
            }
            [methodText appendFormat:@"    - %@  %s\n", sel, types ?: "?"];
        }
        if (methods != NULL) {
            free(methods);
        }

        BOOL classHit = ProbeMatches(classRegex, name);
        if (!classHit && !methodHit) {
            continue;
        }
        Class super = class_getSuperclass(cls);
        [out appendFormat:@"\nCLASS %@ : %s\n%@",
                          name,
                          super != Nil ? class_getName(super) : "-",
                          methodText];
        budget = methodText.length < budget ? budget - methodText.length : 0;
    }
    free(all);
    [out appendFormat:@"\n# END classes=%d\n", total];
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
    NSString *report = ProbeReport();
    ProbeWriteAtomically(report, [documents stringByAppendingPathComponent:@"apelin-probe.txt"]);
    os_log(TweakLog(), "probe written %{public}lu bytes", (unsigned long)report.length);
}

#pragma mark - 入口

__attribute__((constructor)) static void TweakInitialize(void) {
    // Apelin 的 confirm_loaded 认这一行，别删。
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname() ?: "?");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            ProbeRunIfRequested();
        }
    });
}
