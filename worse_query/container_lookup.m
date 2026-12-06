#import "container_lookup.h"
#import <dlfcn.h>
#import <xpc/xpc.h>

typedef void *(*ContainerQueryCreate)(void);
typedef void (*ContainerQuerySetU64)(void *, uint64_t);
typedef void (*ContainerQuerySetIdentifiers)(void *, xpc_object_t);
typedef void *(*ContainerQueryGetResult)(void *);
typedef const char *(*ContainerObjectGetPath)(void *);
typedef void (*ContainerQueryFree)(void *);

NSString *app_container_path_for_bundle_identifier(NSString *bundleID) {
    if (bundleID.length == 0) return nil;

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

    if ([path isEqualToString:@"/var"] || [path hasPrefix:@"/var/"]) {
        path = [@"/private" stringByAppendingString:path];
    }
    return path.length ? path : nil;
}
