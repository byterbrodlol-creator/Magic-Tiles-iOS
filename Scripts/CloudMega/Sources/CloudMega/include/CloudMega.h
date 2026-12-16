#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface CMOperation : NSObject
- (void)cancel;
@end

/// Hide the C++ SDK and its headers from the standalone swiftc app target.
@interface CMDrive : NSObject
- (nullable instancetype)initWithAppKey:(NSString *)appKey NS_SWIFT_NAME(init(key:));
- (void)openSession:(nullable NSString *)session email:(NSString *)email password:(NSString *)password
               code:(NSString *)code result:(void (^)(NSString *_Nullable))result
    NS_SWIFT_NAME(open(session:email:password:code:result:));
- (nullable NSArray<NSDictionary<NSString *,id> *> *)listParent:(NSString *)parent
    NS_SWIFT_NAME(list(parent:));
- (CMOperation *)readNode:(uint64_t)handle offset:(int64_t)offset count:(NSInteger)count
                   result:(void (^)(NSData *_Nullable))result NS_SWIFT_NAME(read(node:offset:count:result:));
- (CMOperation *)writeFile:(NSString *)path name:(NSString *)name result:(void (^)(BOOL))result
    NS_SWIFT_NAME(write(path:name:result:));
- (void)logout;
@end
NS_ASSUME_NONNULL_END
