#import <Foundation/Foundation.h>

/// Returns the application data container path for a bundle identifier.
NSString * _Nullable app_container_path_for_bundle_identifier(NSString *bundleID);

/// Returns installed applications with validated data container paths.
NSArray<NSDictionary<NSString *, NSString *> *> *installed_application_containers(void);
