#import "CloudMega.h"
@import MEGASdk;

@interface CMRequest : NSObject <MEGARequestDelegate>
@property (nonatomic, copy) void (^completion)(BOOL);
@end
@implementation CMRequest
- (void)onRequestFinish:(MEGASdk *)api request:(MEGARequest *)request error:(MEGAError *)error {
    self.completion(error.type == MEGAErrorTypeApiOk);
    self.completion = nil;
}
@end

@interface CMOperation () <MEGATransferDelegate>
@property (nonatomic, strong) MEGASdk *sdk;
@property (nonatomic, strong) NSNumber *tag;
@property (nonatomic, strong) NSMutableData *data;
@property (nonatomic, copy) void (^result)(NSData *);
@property (nonatomic) NSInteger limit;
@property (nonatomic) BOOL cancelled;
@end

@implementation CMOperation
- (void)cancel {
    NSNumber *tag;
    @synchronized (self) {
        self.cancelled = YES;
        tag = self.tag;
    }
    if (tag) [self.sdk cancelTransferByTag:tag.integerValue];
}
- (void)onTransferStart:(MEGASdk *)api transfer:(MEGATransfer *)transfer {
    BOOL stop;
    @synchronized (self) {
        self.tag = @(transfer.tag);
        stop = self.cancelled;
    }
    if (stop) [api cancelTransferByTag:transfer.tag];
}
- (BOOL)onTransferData:(MEGASdk *)api transfer:(MEGATransfer *)transfer buffer:(NSData *)buffer {
    @synchronized (self) {
        if (self.cancelled || self.data.length + buffer.length > self.limit) return NO;
        [self.data appendData:buffer];
        return YES;
    }
}
- (void)onTransferFinish:(MEGASdk *)api transfer:(MEGATransfer *)transfer error:(MEGAError *)error {
    @synchronized (self) {
        self.tag = nil;
        BOOL ok = !self.cancelled && error.type == MEGAErrorTypeApiOk && self.data.length == self.limit;
        if (self.result) self.result(ok ? [self.data copy] : nil);
        self.result = nil;
    }
}
@end

@interface CMDrive ()
@property (nonatomic, strong) MEGASdk *sdk;
@end

@implementation CMDrive
- (instancetype)initWithAppKey:(NSString *)appKey {
    if ((self = [super init])) {
        _sdk = [[MEGASdk alloc] initWithAppKey:appKey userAgent:@"MagicTiles-iOS" basePath:nil];
        if (!_sdk) return nil;
    }
    return self;
}
- (void)openSession:(NSString *)session email:(NSString *)email password:(NSString *)password
               code:(NSString *)code result:(void (^)(NSString *))result {
    CMRequest *login = [CMRequest new];
    login.completion = ^(BOOL ok) {
        if (!ok) { result(nil); return; }
        CMRequest *fetch = [CMRequest new];
        fetch.completion = ^(BOOL ready) { result(ready ? [self.sdk dumpSession] : nil); };
        [self.sdk fetchNodesWithDelegate:fetch];
    };
    if (session.length) [self.sdk fastLoginWithSession:session delegate:login];
    else if (code.length) [self.sdk multiFactorAuthLoginWithEmail:email password:password pin:code delegate:login];
    else [self.sdk loginWithEmail:email password:password delegate:login];
}
- (NSArray<NSDictionary<NSString *,id> *> *)listParent:(NSString *)parent {
    MEGANode *root = parent.length ? [self.sdk nodeForHandle:strtoull(parent.UTF8String,NULL,10)] : self.sdk.rootNode;
    if (!root || !root.isFolder) return nil;
    MEGANodeList *children = [self.sdk childrenForParent:root];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:children.size];
    for (NSInteger i = 0; i < children.size; i++) {
        MEGANode *node = [children nodeAtIndex:i];
        if (!node.name) continue;
        [out addObject:@{@"id": @(node.handle).stringValue, @"name": node.name,
                         @"bytes": node.size ?: @0, @"folder": @(node.isFolder),
                         @"version": node.fingerprint ?: @(node.modificationTime.timeIntervalSince1970).stringValue}];
    }
    return out;
}
- (CMOperation *)readNode:(uint64_t)handle offset:(int64_t)offset count:(NSInteger)count result:(void (^)(NSData *))result {
    CMOperation *op = [CMOperation new];
    MEGANode *node = [self.sdk nodeForHandle:handle];
    if (!node || !node.isFile || count <= 0) { result(nil); return op; }
    op.sdk = self.sdk;
    op.limit = count;
    op.result = result;
    op.data = [NSMutableData dataWithCapacity:count];
    [self.sdk startStreamingNode:node startPos:@(offset) size:@(count) delegate:op];
    return op;
}
- (CMOperation *)writeFile:(NSString *)path name:(NSString *)name result:(void (^)(BOOL))result {
    CMOperation *op = [CMOperation new];
    if (!self.sdk.rootNode) { result(NO); return op; }
    op.sdk = self.sdk;
    op.data = [NSMutableData data];
    op.result = ^(NSData *value) { result(value != nil); };
    MEGAUploadOptions *options = [[MEGAUploadOptions alloc] initWithFileName:name];
    [self.sdk startUploadWithLocalPath:path parent:self.sdk.rootNode cancelToken:nil options:options delegate:op];
    return op;
}
- (void)logout { [self.sdk logout]; }
@end
