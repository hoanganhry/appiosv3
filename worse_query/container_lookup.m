#import "container_lookup.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <xpc/xpc.h>

typedef void *(*ContainerQueryCreate)(void);
typedef void (*ContainerQuerySetU64)(void *, uint64_t);
typedef void (*ContainerQuerySetIdentifiers)(void *, xpc_object_t);
typedef void *(*ContainerQueryGetResult)(void *);
typedef const char *(*ContainerObjectGetPath)(void *);
typedef void (*ContainerQueryFree)(void *);

static void loadLaunchServices(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *frameworks[] = {
            "/System/Library/Frameworks/CoreServices.framework/CoreServices",
            "/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices"
        };
        for (NSUInteger index = 0; index < sizeof(frameworks) / sizeof(frameworks[0]); index++) {
            if (dlopen(frameworks[index], RTLD_LAZY | RTLD_GLOBAL)) break;
        }
    });
}

static id callObjectSelector(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *containerPathFromProxy(id proxy) {
    for (NSString *name in @[@"dataContainerURL", @"containerURL"]) {
        id value = callObjectSelector(proxy, name);
        NSString *path = [value isKindOfClass:[NSURL class]] ? [value path] : value;
        if ([path isKindOfClass:[NSString class]] && path.length > 0) return path;
    }
    return nil;
}

static NSString *validatedAppContainerPath(NSString *path) {
    if (![path isKindOfClass:[NSString class]]) return nil;
    NSString *canonical = path;
    if ([canonical hasPrefix:@"/private/var/"]) {
        canonical = [canonical substringFromIndex:@"/private".length];
    }
    NSString *prefix = @"/var/mobile/Containers/Data/Application/";
    if (![canonical hasPrefix:prefix]) return nil;
    NSString *uuid = [canonical substringFromIndex:prefix.length];
    if ([uuid containsString:@"/"] || ![[NSUUID alloc] initWithUUIDString:uuid]) return nil;
    return [@"/private" stringByAppendingString:canonical];
}

static NSString *launchServicesContainerPath(NSString *bundleID) {
    loadLaunchServices();

    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    id workspace = callObjectSelector(workspaceClass, @"defaultWorkspace");
    for (NSString *listName in @[@"allApplications", @"allInstalledApplications"]) {
        id applications = callObjectSelector(workspace, listName);
        if (![applications isKindOfClass:[NSArray class]]) continue;
        for (id application in (NSArray *)applications) {
            id identifier = callObjectSelector(application, @"bundleIdentifier") ?:
                callObjectSelector(application, @"applicationIdentifier");
            if ([identifier isEqual:bundleID]) {
                NSString *path = containerPathFromProxy(application);
                if (path.length > 0) return path;
            }
        }
    }

    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL proxySelector = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if ([proxyClass respondsToSelector:proxySelector]) {
        id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, proxySelector, bundleID);
        NSString *path = containerPathFromProxy(proxy);
        if (path.length > 0) return path;
    }
    return nil;
}

NSArray<NSDictionary<NSString *, NSString *> *> *installed_application_containers(void) {
    loadLaunchServices();
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    id workspace = callObjectSelector(workspaceClass, @"defaultWorkspace");
    NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *entries = [NSMutableDictionary dictionary];

    for (NSString *listName in @[@"allApplications", @"allInstalledApplications"]) {
        id applications = callObjectSelector(workspace, listName);
        if (![applications isKindOfClass:[NSArray class]]) continue;

        for (id application in (NSArray *)applications) {
            id rawIdentifier = callObjectSelector(application, @"bundleIdentifier") ?:
                callObjectSelector(application, @"applicationIdentifier");
            if (![rawIdentifier isKindOfClass:[NSString class]] || [rawIdentifier length] == 0) continue;
            NSString *bundleID = rawIdentifier;
            NSString *path = app_container_path_for_bundle_identifier(bundleID);
            if (path.length == 0) continue;

            id rawName = callObjectSelector(application, @"localizedName") ?:
                callObjectSelector(application, @"localizedShortName");
            NSString *name = [rawName isKindOfClass:[NSString class]] && [rawName length] > 0
                ? rawName : bundleID;
            entries[bundleID] = @{
                @"bundleID": bundleID,
                @"name": name,
                @"containerPath": path
            };
        }
        if (entries.count > 0) break;
    }

    return [[entries allValues] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [left[@"name"] localizedCaseInsensitiveCompare:right[@"name"]];
    }];
}

NSString *app_container_path_for_bundle_identifier(NSString *bundleID) {
    if (bundleID.length == 0) return nil;

    NSString *launchServicesPath = validatedAppContainerPath(launchServicesContainerPath(bundleID));
    if (launchServicesPath.length > 0) return launchServicesPath;

    static void *library = NULL;
    static ContainerQueryCreate queryCreate;
    static ContainerQuerySetU64 setClass;
    static ContainerQuerySetIdentifiers setIdentifiers;
    static ContainerQuerySetU64 setFlags;
    static ContainerQuerySetU64 setPart;
    static ContainerQueryGetResult getResult;
    static ContainerObjectGetPath getPath;
    static ContainerQueryFree queryFree;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        library = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
        void *symbols = library ?: RTLD_DEFAULT;
        queryCreate = (ContainerQueryCreate)dlsym(symbols, "container_query_create");
        setClass = (ContainerQuerySetU64)dlsym(symbols, "container_query_set_class");
        setIdentifiers = (ContainerQuerySetIdentifiers)dlsym(symbols, "container_query_set_identifiers");
        setFlags = (ContainerQuerySetU64)dlsym(symbols, "container_query_operation_set_flags");
        setPart = (ContainerQuerySetU64)dlsym(symbols, "container_query_operation_set_part");
        getResult = (ContainerQueryGetResult)dlsym(symbols, "container_query_get_single_result");
        getPath = (ContainerObjectGetPath)dlsym(symbols, "container_object_get_path");
        queryFree = (ContainerQueryFree)dlsym(symbols, "container_query_free");
    });

    if (!queryCreate || !setClass || !setIdentifiers || !setFlags || !setPart ||
        !getResult || !getPath || !queryFree) return nil;

    void *query = queryCreate();
    if (!query) return nil;
    setClass(query, 2); // Application data container.
    xpc_object_t identifier = xpc_string_create(bundleID.UTF8String);
    setIdentifiers(query, identifier);
#if !OS_OBJECT_USE_OBJC
    xpc_release(identifier);
#endif
    setPart(query, 0); // Container root.
    setFlags(query, 0x100000000ULL);

    void *result = getResult(query);
    const char *rawPath = result ? getPath(result) : NULL;
    NSString *path = rawPath ? [NSString stringWithUTF8String:rawPath] : nil;
    queryFree(query);

    return validatedAppContainerPath(path);
}
