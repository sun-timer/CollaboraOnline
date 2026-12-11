#import "ImpressTypesetPlan.h"
// -*- Mode: ObjC++; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*-
/*
 * Copyright the Collabora Online contributors.
 *
 * SPDX-License-Identifier: MPL-2.0
 */

#import "AIService.h"

#import "AIConfigurationStore.h"
#import "AIModelConfigStore.h"
#import "AIRequestSession.h"
#import "AiBackendRouter.h"
#import "LocalInferenceEngine.h"
#import "LocalModelStore.h"

#import <CoreFoundation/CoreFoundation.h>
#import <UIKit/UIKit.h>

@interface AIServiceRequest : NSObject
@property (strong, nonatomic) AIRequestSession *session;
@property (copy, nonatomic) AIServiceEventEmitter emitter;
@property (assign, nonatomic) NSInteger statusCode;
@property (copy, nonatomic) NSString *finishReason;
@property (copy, nonatomic) NSDictionary *sourcePayload;
@property (assign, nonatomic) BOOL jsonResponseMode;
/** Non-streaming image generation accumulates the raw JSON response. */
@property (assign, nonatomic) BOOL imageGeneration;
@property (strong, nonatomic) NSMutableData *responseData;
@end

@implementation AIServiceRequest
@end

@interface AIServiceLocalSlot : NSObject
@property (copy, nonatomic) AIServiceEventEmitter emitter;
@property (copy, nonatomic) NSString *requestId;
@property (copy, nonatomic) NSString *documentSessionId;
@property (strong, nonatomic) NSMutableString *fullText;
@end

@implementation AIServiceLocalSlot
@end

@interface AIServiceImageBatch : NSObject
@property (copy, nonatomic) AIServiceEventEmitter emitter;
@property (copy, nonatomic) NSString *documentSessionId;
@property (strong, nonatomic) NSMutableArray<NSString *> *childIds;
@property (strong, nonatomic) NSMutableArray *images;
@property (strong, nonatomic) NSMutableIndexSet *finished;
@property (copy, nonatomic) NSString *lastError;
@end
@implementation AIServiceImageBatch
@end

@interface AIService ()
@property (strong, nonatomic) AIConfigurationStore *configurationStore;
@property (strong, nonatomic) AIModelConfigStore *modelStore;
@property (strong, nonatomic) NSURLSession *urlSession;
@property (strong, nonatomic) NSOperationQueue *delegateQueue;
@property (strong, nonatomic) NSMutableDictionary<NSURLSessionTask *, AIServiceRequest *> *requestsByTask;
@property (strong, nonatomic) NSMutableDictionary<NSString *, AIServiceRequest *> *requestsById;
@property (strong, nonatomic) NSMutableDictionary<NSString *, AIServiceImageBatch *> *imageBatches;
@property (strong, nonatomic) NSMutableDictionary<NSString *, AIServiceLocalSlot *> *localSlotsById;
@property (strong, nonatomic) AiBackendRouter *backendRouter;
@end

@implementation AIService

- (instancetype)init {
    return [self initWithConfigurationStore:[[AIConfigurationStore alloc] init]];
}

- (instancetype)initWithConfigurationStore:(AIConfigurationStore *)configurationStore {
    self = [super init];
    if (self) {
        _configurationStore = configurationStore ?: [[AIConfigurationStore alloc] init];
        _modelStore = [[AIModelConfigStore alloc] init];
        _delegateQueue = [[NSOperationQueue alloc] init];
        _delegateQueue.maxConcurrentOperationCount = 1;
        _requestsByTask = [[NSMutableDictionary alloc] init];
        _requestsById = [[NSMutableDictionary alloc] init];
        _imageBatches = [NSMutableDictionary dictionary];
        _localSlotsById = [[NSMutableDictionary alloc] init];
        _backendRouter = [[AiBackendRouter alloc] init];
        _urlSession = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]
                                                     delegate:self
                                                delegateQueue:_delegateQueue];
    }
    return self;
}

- (void)startRequest:(NSDictionary *)payload
           requestId:(NSString *)requestId
  documentSessionId:(NSString *)documentSessionId
               emit:(AIServiceEventEmitter)emit {
    if (requestId.length == 0 || documentSessionId.length == 0 || emit == nil) {
        return;
    }

    [self cancelRequest:requestId documentSessionId:documentSessionId];
    NSString *taskType = [payload[@"taskType"] isKindOfClass:[NSString class]]
        ? payload[@"taskType"] : @"";
    if ([taskType isEqualToString:@"impress_outline"]) {
        NSDictionary *context = [payload[@"context"] isKindOfClass:[NSDictionary class]]
            ? payload[@"context"] : @{};
        NSString *inputType = [context[@"inputType"] isKindOfClass:[NSString class]]
            ? context[@"inputType"] : @"quick";
        NSString *input = [context[@"userInput"] isKindOfClass:[NSString class]]
            ? context[@"userInput"] : @"";
        NSLog(@"[AI] impress_outline request_started requestId=%@ taskType=%@ inputType=%@ inputChars=%lu",
              requestId, taskType, inputType, (unsigned long)input.length);
    }
    BOOL isImageGeneration = [taskType isEqualToString:@"image_generate"];

    if ([taskType isEqualToString:@"outline"]) {
        NSDictionary *context = [payload[@"context"] isKindOfClass:NSDictionary.class] ? payload[@"context"] : @{};
        NSString *selection = [payload[@"selection"] isKindOfClass:NSString.class] ? payload[@"selection"] : @"";
        NSString *outlineType = [context[@"outlineType"] isKindOfClass:NSString.class] ? context[@"outlineType"] : @"general";
        if ([[selection stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] == 0 &&
            [@[@"general", @"meeting", @"summary"] containsObject:outlineType]) {
            [self emitType:@"ai.done" requestId:requestId documentSessionId:documentSessionId
                   payload:@{@"state": @"ready", @"fullText": [self outlineTemplateForType:outlineType]}
                    emitter:emit];
            return;
        }
    }

    if (isImageGeneration) {
        AIModelType modelType = [self defaultModelTypeForTask:taskType];
        id rawType = payload[@"modelType"];
        if ([rawType isKindOfClass:[NSNumber class]]) {
            NSInteger typeValue = ((NSNumber *)rawType).integerValue;
            if (typeValue >= AIModelTypeBase && typeValue <= AIModelTypeVision) {
                modelType = (AIModelType)typeValue;
            }
        }
        AIModelConfigForm *form = [self.modelStore loadForm:modelType];
        NSString *endpoint = form.url;
        if (![form.endpointMode isEqualToString:@"manual"] && ![[NSURL URLWithString:endpoint].path.lowercaseString hasSuffix:@"/images/generations"]) {
            NSURL *chatURL = [self.modelStore chatCompletionsURLForForm:form error:nil];
            NSURLComponents *parts = chatURL ? [NSURLComponents componentsWithURL:chatURL resolvingAgainstBaseURL:NO] : nil;
            if ([parts.path hasSuffix:@"/chat/completions"])
                parts.path = [[parts.path substringToIndex:parts.path.length - @"/chat/completions".length] stringByAppendingString:@"/images/generations"];
            endpoint = parts.URL.absoluteString;
        }
        NSString *model = form.modelName;
        NSString *apiKey = form.apiKey;
        if (endpoint.length == 0 || model.length == 0) {
            [self emitType:@"ai.error"
                  requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"config_missing", @"message": @"AI 服务尚未配置，请检查模型、接口地址与密钥"}
                   emitter:emit];
            return;
        }
        [self startImageGenerationWithEndpoint:endpoint
                                         model:model
                                        apiKey:apiKey
                                       payload:payload
                                     requestId:requestId
                            documentSessionId:documentSessionId
                                        emit:emit];
        return;
    }

    NSError *messagesError = nil;
    NSArray *messages = [self messagesForPayload:payload error:&messagesError];
    if (messages == nil) {
        NSString *errorCode = messagesError.code == 2
            ? @"unsupported_task_type" : @"invalid_payload";
        if ([taskType isEqualToString:@"impress_outline"]) {
            NSLog(@"[AI] impress_outline messages_failed requestId=%@ taskType=%@ code=%@",
                  requestId, taskType, errorCode);
        }
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{
                      @"code": errorCode,
                      @"message": messagesError.localizedDescription ?: @"Invalid AI payload",
                  }
                   emitter:emit];
        return;
    }

    NSString *modelMode = [payload[@"modelMode"] isKindOfClass:[NSString class]]
        ? payload[@"modelMode"] : @"cloud";
    NSInteger docCharCount = 0;
    NSString *selection = [payload[@"selection"] isKindOfClass:[NSString class]] ? payload[@"selection"] : @"";
    if ([taskType isEqualToString:@"doc_qa"]) {
        docCharCount = selection.length;
    }
    AiBackendLocalModelState *localState = [LocalModelStore.shared backendRouterState];
    AiBackendResolvedRoute *route = [self.backendRouter resolveTaskType:taskType
                                                              modelMode:modelMode
                                                            docCharCount:docCharCount
                                                              localState:localState];
    BOOL useLocalBackend = route.backend == AiBackendKindLocal;
    if ([taskType isEqualToString:@"impress_outline"]) {
        NSLog(@"[AI] impress_outline route requestId=%@ taskType=%@ backend=%@ reason=%@",
              requestId, taskType,
              route.backend == AiBackendKindLocal ? @"local" : @"cloud",
              route.reason ?: @"unknown");
    }
    if (useLocalBackend) {
        [self startLocalRequestWithMessages:messages
                                   taskType:taskType
                                  requestId:requestId
                         documentSessionId:documentSessionId
                                       emit:emit];
        return;
    }

    AIModelType modelType = [self defaultModelTypeForTask:taskType];
    id rawType = payload[@"modelType"];
    if ([rawType isKindOfClass:[NSNumber class]]) {
        NSInteger typeValue = ((NSNumber *)rawType).integerValue;
        if (typeValue >= AIModelTypeBase && typeValue <= AIModelTypeVision) {
            modelType = (AIModelType)typeValue;
        }
    }
    AIModelConfigForm *form = [self.modelStore loadForm:modelType];
    NSString *endpoint = form.url;
    NSString *model = form.modelName;
    NSString *apiKey = form.apiKey;
    if (endpoint.length == 0 || model.length == 0) {
        NSError *configurationError = nil;
        AIConfiguration *configuration = [self.configurationStore configurationWithError:&configurationError];
        if (configuration != nil && configuration.endpoint.length > 0) {
            endpoint = configuration.endpoint;
            model = configuration.model ?: model;
            apiKey = configuration.apiKey ?: apiKey;
        }
    }
    if (endpoint.length == 0 || model.length == 0) {
        if ([taskType isEqualToString:@"impress_outline"]) {
            NSLog(@"[AI] impress_outline config_failed requestId=%@ code=config_missing", requestId);
        }
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"config_missing", @"message": @"AI 服务尚未配置，请检查模型、接口地址与密钥"}
                   emitter:emit];
        return;
    }
    form.url = endpoint;

    NSError *endpointError = nil;
    NSURL *url = [self.modelStore chatCompletionsURLForForm:form error:&endpointError];
    if (url == nil) {
        if ([taskType isEqualToString:@"impress_outline"]) {
            NSLog(@"[AI] impress_outline config_failed requestId=%@ code=config_invalid", requestId);
        }
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"config_invalid", @"message": @"AI endpoint is invalid"}
                   emitter:emit];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 30.0;
    [request setValue:@"application/json; charset=UTF-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
    if (apiKey.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey]
            forHTTPHeaderField:@"Authorization"];
    }

    NSMutableDictionary *body = [@{
        @"model": model,
        @"stream": @YES,
        @"messages": messages,
    } mutableCopy];
    [body addEntriesFromDictionary:[self.modelStore samplingBodyFieldsForForm:form]];
    BOOL structuredPpt = [taskType isEqualToString:@"impress_outline"] || [taskType isEqualToString:@"impress_generate"]
        || [taskType isEqualToString:@"impress_typeset"];
    NSDictionary *context = [payload[@"context"] isKindOfClass:NSDictionary.class] ? payload[@"context"] : @{};
    BOOL jsonResponseMode = structuredPpt && ![context[@"__pptPlainJsonRetry"] boolValue];
    if (structuredPpt) {
        // These replies are machine-readable data, not conversational prose.
        // Penalizing repeated tokens also penalizes JSON keys and punctuation.
        if (jsonResponseMode) body[@"response_format"] = @{@"type": @"json_object"};
    }
    if ([taskType isEqualToString:@"impress_outline"]) {
        NSLog(@"[AI] impress_outline request_prepared requestId=%@ taskType=%@ maxTokens=%@ jsonMode=%@",
              requestId, taskType, body[@"max_tokens"], jsonResponseMode ? @"yes" : @"no");
    }
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

    AIServiceRequest *serviceRequest = [[AIServiceRequest alloc] init];
    serviceRequest.session = [[AIRequestSession alloc] initWithRequestId:requestId
                                                       documentSessionId:documentSessionId];
    serviceRequest.emitter = [emit copy];
    serviceRequest.sourcePayload = structuredPpt ? [payload copy] : nil;
    serviceRequest.jsonResponseMode = jsonResponseMode;
    serviceRequest.responseData = [NSMutableData data];
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request];
    [serviceRequest.session bindTask:task];
    self.requestsByTask[task] = serviceRequest;
    self.requestsById[requestId] = serviceRequest;

    [self emitType:@"ai.state"
          requestId:requestId
       documentSessionId:documentSessionId
              payload:@{@"state": @"loading"}
               emitter:emit];
    [task resume];
}

- (void)startImageGenerationWithEndpoint:(NSString *)endpoint
                                   model:(NSString *)model
                                  apiKey:(NSString *)apiKey
                                 payload:(NSDictionary *)payload
                               requestId:(NSString *)requestId
                      documentSessionId:(NSString *)documentSessionId
                                  emit:(AIServiceEventEmitter)emit {
    NSInteger count = [payload[@"n"] respondsToSelector:@selector(integerValue)] ? [payload[@"n"] integerValue] : 1;
    if (count < 1 || count > 4) {
        [self emitType:@"ai.error" requestId:requestId documentSessionId:documentSessionId payload:@{@"code":@"invalid_payload", @"message":@"图片数量必须为 1 至 4 张"} emitter:emit]; return;
    }
    if (count > 1) {
        // Independent one-image requests also support providers that only accept n=1.
        AIServiceImageBatch *batch = [AIServiceImageBatch new]; batch.documentSessionId = documentSessionId; batch.emitter = emit;
        batch.childIds = [NSMutableArray array]; batch.images = [NSMutableArray array]; batch.finished = [NSMutableIndexSet indexSet];
        for (NSInteger i = 0; i < count; i++) {
            [batch.childIds addObject:[requestId stringByAppendingFormat:@"-image-%ld", (long)i]];
            [batch.images addObject:NSNull.null];
        }
        self.imageBatches[requestId] = batch;
        [self emitType:@"ai.state" requestId:requestId documentSessionId:documentSessionId payload:@{@"state":@"loading"} emitter:emit];
        NSMutableDictionary *single = [payload mutableCopy]; single[@"n"] = @1;
        for (NSInteger i = 0; i < count; i++) {
            [self startImageGenerationWithEndpoint:endpoint model:model apiKey:apiKey payload:single requestId:batch.childIds[i] documentSessionId:documentSessionId emit:^(NSString *type, NSString *rid, NSString *sid, NSDictionary *result) {
                if (self.imageBatches[requestId] != batch || [batch.finished containsIndex:i]) return;
                if ([type isEqualToString:@"ai.done"] && [result[@"imageBase64"] isKindOfClass:NSString.class]) batch.images[i] = result[@"imageBase64"];
                else if ([type isEqualToString:@"ai.error"]) batch.lastError = result[@"message"];
                else if (!([type isEqualToString:@"ai.state"] && [result[@"state"] isEqualToString:@"cancelled"])) return;
                [batch.finished addIndex:i];
                if (batch.finished.count != count) return;
                [self.imageBatches removeObjectForKey:requestId];
                NSMutableArray *images = [NSMutableArray array];
                for (id image in batch.images) if ([image isKindOfClass:NSString.class]) [images addObject:image];
                if (images.count) {
                    NSString *warning = images.count == count ? @"" : [NSString stringWithFormat:@"已生成 %lu/%ld 张，部分图片生成失败，可重新生成", (unsigned long)images.count, (long)count];
                    [self emitType:@"ai.done" requestId:requestId documentSessionId:documentSessionId payload:@{@"images":images, @"imageBase64":images.firstObject, @"warning":warning} emitter:emit];
                } else [self emitType:@"ai.error" requestId:requestId documentSessionId:documentSessionId payload:@{@"code":@"image_batch_failed", @"message":batch.lastError ?: @"图片生成失败，请重试"} emitter:emit];
            }];
        }
        return;
    }
    NSURL *endpointURL = [NSURL URLWithString:endpoint];
    if (!endpointURL.host.length || ![@[@"http", @"https"] containsObject:endpointURL.scheme.lowercaseString]) {
        [self emitType:@"ai.error" requestId:requestId documentSessionId:documentSessionId payload:@{@"code":@"config_invalid", @"message":@"图片接口地址无效，请检查模型配置"} emitter:emit]; return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpointURL];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 60.0;
    [request setValue:@"application/json; charset=UTF-8" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (apiKey.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey]
            forHTTPHeaderField:@"Authorization"];
    }
    NSString *size = [payload[@"size"] isKindOfClass:[NSString class]]
        ? payload[@"size"] : @"1024x1024";
    // MobileAiImageDialog sends the description in selection. Keep prompt
    // support for callers that already use the image API field name.
    NSString *prompt = [payload[@"prompt"] isKindOfClass:[NSString class]]
        ? [payload[@"prompt"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (prompt.length == 0 && [payload[@"selection"] isKindOfClass:[NSString class]]) {
        prompt = [payload[@"selection"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    if (prompt.length == 0) {
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"invalid_payload", @"message": @"请输入图片描述"}
                   emitter:emit];
        return;
    }
    NSDictionary *body = @{
        @"model": model,
        @"prompt": prompt,
        @"size": size.length > 0 ? size : @"1024x1024",
        @"n": @1,
    };

    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

    AIServiceRequest *serviceRequest = [[AIServiceRequest alloc] init];
    serviceRequest.session = [[AIRequestSession alloc] initWithRequestId:requestId
                                                       documentSessionId:documentSessionId];
    serviceRequest.emitter = [emit copy];
    serviceRequest.imageGeneration = YES;
    serviceRequest.responseData = [[NSMutableData alloc] init];
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request];
    [serviceRequest.session bindTask:task];
    self.requestsByTask[task] = serviceRequest;
    self.requestsById[requestId] = serviceRequest;

    [self emitType:@"ai.state"
          requestId:requestId
       documentSessionId:documentSessionId
              payload:@{@"state": @"loading"}
               emitter:emit];
    [task resume];
}

- (AIModelType)defaultModelTypeForTask:(NSString *)taskType {
    if ([taskType isEqualToString:@"image_generate"]) {
        return AIModelTypeImage;
    }
    if ([taskType isEqualToString:@"text_extract"]) {
        return AIModelTypeVision;
    }
    return AIModelTypeBase;
}

- (void)cancelRequest:(NSString *)requestId
   documentSessionId:(NSString *)documentSessionId {
    AIServiceImageBatch *batch = self.imageBatches[requestId];
    if (batch && [batch.documentSessionId isEqualToString:documentSessionId]) {
        [self.imageBatches removeObjectForKey:requestId];
        for (NSString *child in batch.childIds) [self cancelRequest:child documentSessionId:documentSessionId];
        [self emitType:@"ai.state" requestId:requestId documentSessionId:documentSessionId payload:@{@"state":@"cancelled"} emitter:batch.emitter];
        return;
    }
    AIServiceLocalSlot *localSlot = self.localSlotsById[requestId];
    if (localSlot != nil
        && [localSlot.documentSessionId isEqualToString:documentSessionId]) {
        [[LocalInferenceEngine shared] cancelRequestId:requestId];
        AIServiceEventEmitter emitter = localSlot.emitter;
        [self.localSlotsById removeObjectForKey:requestId];
        [self emitType:@"ai.state"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"state": @"cancelled"}
                   emitter:emitter];
        return;
    }

    AIServiceRequest *serviceRequest = self.requestsById[requestId];
    if (serviceRequest == nil
        || ![serviceRequest.session.documentSessionId isEqualToString:documentSessionId]) {
        return;
    }

    [serviceRequest.session cancel];
    [self removeRequest:serviceRequest];
    [self emitType:@"ai.state"
          requestId:requestId
       documentSessionId:documentSessionId
              payload:@{@"state": @"cancelled"}
               emitter:serviceRequest.emitter];
}

- (void)cancelRequestsForDocumentSession:(NSString *)documentSessionId {
    for (NSString *key in self.imageBatches.allKeys.copy) {
        if ([self.imageBatches[key].documentSessionId isEqualToString:documentSessionId]) [self cancelRequest:key documentSessionId:documentSessionId];
    }
    NSArray<NSString *> *localRequestIds = [self.localSlotsById.allKeys copy];
    for (NSString *requestId in localRequestIds) {
        AIServiceLocalSlot *slot = self.localSlotsById[requestId];
        if ([slot.documentSessionId isEqualToString:documentSessionId]) {
            [self cancelRequest:requestId documentSessionId:documentSessionId];
        }
    }
    NSArray<AIServiceRequest *> *requests = [self.requestsById.allValues copy];
    for (AIServiceRequest *serviceRequest in requests) {
        if ([serviceRequest.session.documentSessionId isEqualToString:documentSessionId]) {
            [self cancelRequest:serviceRequest.session.requestId
            documentSessionId:documentSessionId];
        }
    }
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition disposition))completionHandler {
    AIServiceRequest *serviceRequest = self.requestsByTask[dataTask];
    if (serviceRequest == nil || !serviceRequest.session.canEmit) {
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
    serviceRequest.statusCode = httpResponse.statusCode;
    if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
        if ([serviceRequest.session.requestId hasPrefix:@"impress-outline-"]) {
            NSLog(@"[AI] impress_outline http_error status=%ld", (long)httpResponse.statusCode);
        }
        if (serviceRequest.imageGeneration) {
            completionHandler(NSURLSessionResponseAllow);
            return;
        }
        completionHandler(NSURLSessionResponseCancel);
        // A few otherwise compatible providers reject response_format. Retry
        // once without that optional field, retaining the same UI request id.
        if (serviceRequest.jsonResponseMode && serviceRequest.sourcePayload != nil &&
            (httpResponse.statusCode == 400 || httpResponse.statusCode == 422)) {
            NSMutableDictionary *retry = [serviceRequest.sourcePayload mutableCopy];
            id originalContext = retry[@"context"];
            NSMutableDictionary *context = [originalContext isKindOfClass:NSDictionary.class]
                ? [originalContext mutableCopy] : [NSMutableDictionary dictionary];
            context[@"__pptPlainJsonRetry"] = @YES;
            retry[@"context"] = context;
            NSString *rid = serviceRequest.session.requestId;
            NSString *sid = serviceRequest.session.documentSessionId;
            AIServiceEventEmitter emitter = serviceRequest.emitter;
            [serviceRequest.session cancel];
            [self removeRequest:serviceRequest];
            NSLog(@"[AI] ppt_json_mode_fallback requestId=%@ status=%ld", rid, (long)httpResponse.statusCode);
            [self startRequest:retry requestId:rid documentSessionId:sid emit:emitter];
            return;
        }
        [self finishErrorForRequest:serviceRequest code:[NSString stringWithFormat:@"http_%ld",
                                                         (long)httpResponse.statusCode]
                            message:@"AI 网络请求失败，请检查连接后重试"];
        return;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
    AIServiceRequest *serviceRequest = self.requestsByTask[dataTask];
    if (serviceRequest == nil || ![serviceRequest.session canEmit]) {
        return;
    }
    if (serviceRequest.imageGeneration) {
        [serviceRequest.responseData appendData:data];
        return;
    }
    // Compatible providers may ignore stream=true and return normal JSON.
    // Retain bytes until the first SSE text is received, for that fallback.
    if (serviceRequest.session.fullText.length == 0) {
        if (serviceRequest.responseData == nil) serviceRequest.responseData = [NSMutableData data];
        [serviceRequest.responseData appendData:data];
    } else {
        serviceRequest.responseData = nil;
    }
    for (NSString *line in [serviceRequest.session consumeLinesFromData:data]) {
        if ([line hasPrefix:@"data:"]) {
            [self handleSSEData:[line substringFromIndex:5] request:serviceRequest];
        }
    }
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    AIServiceRequest *serviceRequest = self.requestsByTask[task];
    if (serviceRequest == nil) {
        return;
    }

    if (serviceRequest.session.isCancelled) {
        [self removeRequest:serviceRequest];
        return;
    }
    if (error != nil && ![error.domain isEqualToString:NSURLErrorDomain]) {
        [self finishErrorForRequest:serviceRequest code:@"request_failed"
                            message:@"AI 网络请求失败，请检查连接后重试"];
        return;
    }
    if (error != nil && error.code != NSURLErrorCancelled) {
        [self finishErrorForRequest:serviceRequest code:@"request_failed"
                            message:@"AI 网络请求失败，请检查连接后重试"];
        return;
    }
    if (serviceRequest.imageGeneration) {
        [self finishImageGenerationForRequest:serviceRequest];
        return;
    }
    for (NSString *line in [serviceRequest.session consumePendingLines]) {
        if ([line hasPrefix:@"data:"]) {
            [self handleSSEData:[line substringFromIndex:5] request:serviceRequest];
        }
    }
    if (serviceRequest.session.fullText.length == 0 && serviceRequest.responseData.length > 0) {
        id response = [NSJSONSerialization JSONObjectWithData:serviceRequest.responseData options:0 error:nil];
        if ([response isKindOfClass:NSDictionary.class]) {
            id choices = response[@"choices"];
            NSDictionary *choice = [choices isKindOfClass:NSArray.class] && [choices count] > 0 &&
                [choices[0] isKindOfClass:NSDictionary.class] ? choices[0] : nil;
            id message = choice[@"message"];
            NSString *content = [message isKindOfClass:NSDictionary.class] &&
                [message[@"content"] isKindOfClass:NSString.class] ? message[@"content"] : nil;
            if (content.length == 0 && [choice[@"text"] isKindOfClass:NSString.class]) content = choice[@"text"];
            if (content.length > 0) [serviceRequest.session appendDelta:content];
            if ([choice[@"finish_reason"] isKindOfClass:NSString.class]) serviceRequest.finishReason = choice[@"finish_reason"];
            if ([response[@"error"] isKindOfClass:NSDictionary.class]) {
                [self finishErrorForRequest:serviceRequest code:@"provider_error" message:@"AI服务返回错误，请检查模型配置后重试"];
                return;
            }
        }
    }
    // A successful response can end at a line boundary without a [DONE]
    // sentinel. There may then be no pending lines, but the request still
    // needs a terminal event so the UI can leave its generating state.
    [self finishDoneForRequest:serviceRequest];
}

- (void)handleSSEData:(NSString *)rawData request:(AIServiceRequest *)serviceRequest {
    NSString *data = [rawData stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (data.length == 0 || ![serviceRequest.session canEmit]) {
        return;
    }
    if ([data isEqualToString:@"[DONE]"]) {
        [self finishDoneForRequest:serviceRequest];
        return;
    }

    NSData *jsonData = [data dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *chunk = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
    NSDictionary *providerError = [chunk isKindOfClass:NSDictionary.class] && [chunk[@"error"] isKindOfClass:NSDictionary.class]
        ? chunk[@"error"] : nil;
    if (providerError != nil) {
        [self finishErrorForRequest:serviceRequest code:@"provider_error"
                            message:@"AI服务返回错误，请检查模型配置后重试"];
        return;
    }
    id choices = [chunk isKindOfClass:[NSDictionary class]] ? chunk[@"choices"] : nil;
    NSDictionary *choice = [choices isKindOfClass:NSArray.class] && [choices count] > 0 && [choices[0] isKindOfClass:[NSDictionary class]]
        ? choices[0] : nil;
    NSString *finishReason = [choice[@"finish_reason"] isKindOfClass:NSString.class]
        ? choice[@"finish_reason"] : @"";
    if (finishReason.length > 0) {
        serviceRequest.finishReason = finishReason;
        if ([serviceRequest.session.requestId hasPrefix:@"impress-outline-"]) {
            NSLog(@"[AI] impress_outline stream_finish requestId=%@ finishReason=%@",
                  serviceRequest.session.requestId, finishReason);
        }
    }
    NSDictionary *delta = [choice[@"delta"] isKindOfClass:[NSDictionary class]]
        ? choice[@"delta"] : nil;
    NSString *text = [delta[@"content"] isKindOfClass:[NSString class]] ? delta[@"content"] : nil;
    id message = choice[@"message"];
    if (text.length == 0 && [message isKindOfClass:NSDictionary.class] &&
        [message[@"content"] isKindOfClass:NSString.class]) {
        text = message[@"content"];
    }
    if (text.length == 0 && [choice[@"text"] isKindOfClass:[NSString class]]) {
        text = choice[@"text"];
    }
    if (text.length > 0) {
        [serviceRequest.session appendDelta:text];
        [self emitType:@"ai.state"
              requestId:serviceRequest.session.requestId
           documentSessionId:serviceRequest.session.documentSessionId
                  payload:@{@"state": @"streaming"}
                   emitter:serviceRequest.emitter];
        [self emitType:@"ai.stream"
              requestId:serviceRequest.session.requestId
           documentSessionId:serviceRequest.session.documentSessionId
                  payload:@{@"state": @"streaming", @"delta": text}
                   emitter:serviceRequest.emitter];
    }
    // OpenAI-compatible streams often put the final content and finish_reason
    // in the same frame. Preserve that content before completing immediately.
    if (finishReason.length > 0) {
        [self finishDoneForRequest:serviceRequest];
    }
}

- (void)completeImageData:(NSData *)data request:(AIServiceRequest *)request {
    if (![request.session canEmit]) return;
    UIImage *image = data.length ? [UIImage imageWithData:data] : nil;
    NSData *png = image ? UIImagePNGRepresentation(image) : nil;
    if (!png.length) {
        [self finishErrorForRequest:request code:@"image_decode_failed" message:@"生成结果不是可解码的图片，请检查图像模型配置"];
        return;
    }
    if (![request.session markTerminal]) return;
    [self emitType:@"ai.done" requestId:request.session.requestId documentSessionId:request.session.documentSessionId
        payload:@{@"state":@"ready", @"imageBase64":[png base64EncodedStringWithOptions:0]} emitter:request.emitter];
    [self removeRequest:request];
}

- (void)finishImageGenerationForRequest:(AIServiceRequest *)request {
    if (![request.session canEmit]) return;
    id response = [NSJSONSerialization JSONObjectWithData:request.responseData options:0 error:nil];
    if (request.statusCode < 200 || request.statusCode >= 300) {
        NSString *reason = request.statusCode == 401 || request.statusCode == 403 ? @"图片服务鉴权失败，请检查密钥和权限" :
            request.statusCode == 404 || request.statusCode == 405 ? @"图片接口不存在或不支持，请检查图片模型和接口地址" :
            request.statusCode == 429 ? @"图片服务请求受限或额度不足，请稍后重试" :
            request.statusCode == 400 || request.statusCode == 422 ? @"图片服务不接受当前模型或参数，请检查配置" : @"图片服务暂时不可用，请稍后重试";
        [self finishErrorForRequest:request code:[NSString stringWithFormat:@"http_%ld", (long)request.statusCode] message:reason]; return;
    }
    if (![response isKindOfClass:NSDictionary.class]) {
        [self finishErrorForRequest:request code:@"image_response_invalid" message:@"图片生成响应解析失败"]; return;
    }
    NSArray *items = [response[@"data"] isKindOfClass:NSArray.class] ? response[@"data"] : @[];
    for (id item in items) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *encoded = [item[@"b64_json"] isKindOfClass:NSString.class] ? item[@"b64_json"] : nil;
        if (encoded.length) {
            [self completeImageData:[[NSData alloc] initWithBase64EncodedString:encoded options:0] request:request]; return;
        }
        NSString *address = [item[@"url"] isKindOfClass:NSString.class] ? item[@"url"] : nil;
        NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
        if (url.host.length && [@[@"https", @"http"] containsObject:url.scheme.lowercaseString]) {
            // A new unauthenticated request: never forward the model API key.
            NSMutableURLRequest *download = [NSMutableURLRequest requestWithURL:url]; download.timeoutInterval = 60;
            NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:download completionHandler:^(NSData *data, NSURLResponse *reply, NSError *error) {
                [self.urlSession.delegateQueue addOperationWithBlock:^{
                    if (![request.session canEmit]) return;
                    NSInteger status = [(NSHTTPURLResponse *)reply statusCode];
                    if (error || status < 200 || status >= 300)
                        [self finishErrorForRequest:request code:@"image_download_failed" message:@"图片已生成，但下载失败，请重试"];
                    else [self completeImageData:data request:request];
                }];
            }];
            [request.session bindTask:task]; [task resume]; return;
        }
    }
    [self finishErrorForRequest:request code:@"image_response_invalid" message:@"图片响应缺少有效的图片数据或地址，请检查接口类型"];
}

- (void)finishDoneForRequest:(AIServiceRequest *)serviceRequest {
    if (serviceRequest.session.fullText.length == 0) {
        [self finishErrorForRequest:serviceRequest code:@"empty_response"
                            message:@"AI 未返回可用内容，请重试"];
        return;
    }
    if (![serviceRequest.session markTerminal]) {
        return;
    }
    // finish_reason is terminal even when a provider leaves its HTTP stream open.
    [serviceRequest.session cancel];
    if ([serviceRequest.session.requestId hasPrefix:@"impress-outline-"]) {
        NSLog(@"[AI] impress_outline stream_done requestId=%@ chars=%lu finishReason=%@",
              serviceRequest.session.requestId,
              (unsigned long)serviceRequest.session.fullText.length,
              serviceRequest.finishReason ?: @"unknown");
    }
    NSMutableDictionary *payload = [@{
        @"state": @"ready",
        @"fullText": serviceRequest.session.fullText,
    } mutableCopy];
    if (serviceRequest.finishReason.length > 0) {
        payload[@"finishReason"] = serviceRequest.finishReason;
    }
    if ([serviceRequest.finishReason isEqualToString:@"length"] &&
        serviceRequest.session.fullText.length > 0) {
        payload[@"truncated"] = @YES;
        payload[@"warning"] = @"内容达到模型长度上限，以下为已生成内容。";
    }
    [self emitType:@"ai.done"
          requestId:serviceRequest.session.requestId
       documentSessionId:serviceRequest.session.documentSessionId
              payload:payload
               emitter:serviceRequest.emitter];
    [self removeRequest:serviceRequest];
}

- (void)finishErrorForRequest:(AIServiceRequest *)serviceRequest
                         code:(NSString *)code
                       message:(NSString *)message {
    if (![serviceRequest.session markTerminal]) {
        return;
    }
    [serviceRequest.session cancel];
    if ([serviceRequest.session.requestId hasPrefix:@"impress-outline-"]) {
        NSLog(@"[AI] impress_outline request_failed requestId=%@ status=%ld code=%@",
              serviceRequest.session.requestId, (long)serviceRequest.statusCode, code ?: @"unknown");
    }
    [self emitType:@"ai.error"
          requestId:serviceRequest.session.requestId
       documentSessionId:serviceRequest.session.documentSessionId
              payload:@{@"code": code ?: @"request_failed",
                        @"message": message ?: @"AI request failed"}
               emitter:serviceRequest.emitter];
    [self removeRequest:serviceRequest];
}

- (void)removeRequest:(AIServiceRequest *)serviceRequest {
    NSArray<NSURLSessionTask *> *tasks = [self.requestsByTask allKeysForObject:serviceRequest];
    for (NSURLSessionTask *task in tasks) {
        [self.requestsByTask removeObjectForKey:task];
    }
    [self.requestsById removeObjectForKey:serviceRequest.session.requestId];
}

- (void)emitType:(NSString *)type
       requestId:(NSString *)requestId
    documentSessionId:(NSString *)documentSessionId
           payload:(NSDictionary *)payload
            emitter:(AIServiceEventEmitter)emitter {
    if (emitter == nil) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        emitter(type, requestId, documentSessionId, payload ?: @{});
    });
}

- (NSArray *)messagesForPayload:(NSDictionary *)payload error:(NSError **)error {
    NSString *taskType = [payload[@"taskType"] isKindOfClass:[NSString class]]
        ? payload[@"taskType"] : @"";
    if ([taskType isEqualToString:@"impress_typeset"]) {
        NSString *requirement = [payload[@"requirement"] isKindOfClass:NSString.class] ? payload[@"requirement"] : nil;
        NSDictionary *slide = [payload[@"slide"] isKindOfClass:NSDictionary.class] ? payload[@"slide"] : nil;
        if (!requirement.length || !slide) {
            if (error) *error = [NSError errorWithDomain:@"ImpressTypeset" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"缺少排版要求或当前页结构"}];
            return nil;
        }
        return [ImpressTypesetPlan messagesForRequirement:requirement slide:slide];
    }
    NSString *text = [payload[@"selection"] isKindOfClass:[NSString class]]
        ? [payload[@"selection"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    NSString *rawSelection = [payload[@"selection"] isKindOfClass:[NSString class]] ? payload[@"selection"] : @"";
    if (([taskType isEqualToString:@"expand"] || [taskType isEqualToString:@"condense"] ||
         [taskType isEqualToString:@"rewrite"]) && [self unicodeCodePointCount:rawSelection] > 5000) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"选中内容不可超过5000字符"}];
        }
        return nil;
    }
    NSDictionary *context = [payload[@"context"] isKindOfClass:[NSDictionary class]]
        ? payload[@"context"] : @{};
    BOOL isConversation = [taskType isEqualToString:@"chat"]
        || [taskType isEqualToString:@"doc_qa"];
    NSString *conversationPrompt = [context[@"prompt"] isKindOfClass:[NSString class]]
        ? [context[@"prompt"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    BOOL docQaFirstTurn = [payload[@"docQaFirstTurn"] respondsToSelector:@selector(boolValue)]
        ? [payload[@"docQaFirstTurn"] boolValue] : NO;
    if ([taskType isEqualToString:@"doc_qa"] && docQaFirstTurn && text.length == 0) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"文档全文提取失败"}];
        }
        return nil;
    }
    BOOL isDocumentLevelTask = [taskType isEqualToString:@"outline"]
        || [taskType isEqualToString:@"article_generate"]
        || [taskType isEqualToString:@"text_extract"]
        || [taskType isEqualToString:@"impress_outline"]
        || [taskType isEqualToString:@"impress_generate"];
    if (text.length == 0 && !isDocumentLevelTask
        && (!isConversation || conversationPrompt.length == 0)) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"Request text is empty"}];
        }
        return nil;
    }

    NSString *systemPrompt = nil;
    NSString *userPrompt = nil;
    if (isConversation) {
        if ([taskType isEqualToString:@"doc_qa"] && docQaFirstTurn && text.length > 0) {
            systemPrompt =
                @"你是文档问答助手，请只基于以下文档内容回答问题；若文档未包含答案，请明确说明。";
            userPrompt = [NSString stringWithFormat:@"【全文内容】\n%@\n\n【用户问题】\n%@",
                text, conversationPrompt];
        } else {
            systemPrompt = [taskType isEqualToString:@"doc_qa"]
                ? @"你是文档问答助手。只根据提供的文档上下文回答问题；如果上下文不足，请明确说明。"
                : @"你是办公助手，请清晰、准确地回答用户消息。";
            NSMutableString *prompt = [NSMutableString stringWithString:conversationPrompt];
            if (text.length > 0) {
                [prompt insertString:[NSString stringWithFormat:@"\n\n文档上下文：\n---\n%@\n---", text]
                              atIndex:0];
            }
            userPrompt = prompt;
        }
    } else if ([taskType isEqualToString:@"calc_formula"]) {
        NSString *cellAddress = [context[@"cellAddress"] isKindOfClass:[NSString class]]
            ? [context[@"cellAddress"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSMutableString *sys = [NSMutableString stringWithString:
            @"你是 Excel/Calc 公式生成助手。根据用户用自然语言描述的公式需求，生成对应的电子表格函数公式。\n"
             "要求：\n"
             "1. 只返回公式本身（如 =AVERAGE(A1:A10)），不要包含任何解释或额外内容\n"
             "2. 公式必须以 = 开头\n"
             "3. 注意单元格引用语法，非中文函数的 region 使用英文函数名\n"
             "4. 如果用户指定了筛选条件（如「大于 10」），请确保公式语法正确\n"];
        if (cellAddress.length > 0) {
            [sys appendFormat:@"\n当前选中单元格：%@，注意相对引用。", cellAddress];
        }
        [sys appendString:
            @"\n\n示例：\n"
             "用户：计算 A1 到 A10 的平均值\n"
             "公式：=AVERAGE(A1:A10)\n"
             "用户：计算 B 列的和\n"
             "公式：=SUM(B:B)"];
        systemPrompt = sys;
        userPrompt = text;
    } else if ([taskType isEqualToString:@"calc_data_analysis"]) {
        NSString *cellRange = [context[@"cellRange"] isKindOfClass:[NSString class]]
            ? [context[@"cellRange"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSString *cellData = [context[@"cellData"] isKindOfClass:[NSString class]]
            ? context[@"cellData"] : @"";
        systemPrompt =
            @"你是电子表格数据分析助手。根据用户提供的表格数据和问题，进行数据分析。\n"
             "数据只作为分析参考，不要输出 JSON，直接用中文给出分析结论。\n"
             "分析内容包括（根据数据情况选择性提供）：\n"
             "- 数据概览：总行数、列数、关键字段\n"
             "- 统计摘要：合计、平均值、最大值、最小值（针对数值列）\n"
             "- 数据分布：是否有异常值、空值、重复\n"
             "- 业务洞察：基于数据内容的发现和建议\n"
             "- 回答用户的具体问题\n\n"
             "格式要求：\n"
             "- 用中文，简明扼要\n"
             "- 重要数据用数字突出\n"
             "- 不加 Markdown 代码块\n";
        userPrompt = [NSString stringWithFormat:
            @"选中数据（范围：%@）：\n%@\n\n用户问题：%@",
            cellRange.length > 0 ? cellRange : @"未知",
            cellData.length > 0 ? cellData : @"（无数据）",
            text];
    } else if ([taskType isEqualToString:@"calc_cond_format"]) {
        NSString *cellRange = [context[@"cellRange"] isKindOfClass:[NSString class]]
            ? [context[@"cellRange"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSString *cellData = [context[@"cellData"] isKindOfClass:[NSString class]]
            ? context[@"cellData"] : @"";
        systemPrompt = [NSString stringWithFormat:
            @"你是 Excel/Calc 条件格式助手。根据选中数据和用户需求，只返回 JSON（不要 Markdown 代码块）。\n"
             "选中范围：%@\n选中数据：\n%@\n"
             "JSON 字段：conditionType(greater|less|equal|between|top_n|bottom_n|above_average|below_average|duplicate|unique|contains_text|formula|clear),"
             "value,value2,range,format{backgroundColor,fontColor,fontBold,fontItalic},description。\n"
             "clear 仅清除条件格式，不得清除直接格式。清除直接格式请使用数据处理的 clear_formatting。未指定样式时默认浅黄色背景。颜色用 #RRGGBB。",
            cellRange.length > 0 ? cellRange : @"未知",
            cellData.length > 0 ? cellData : @"（无数据）"];
        userPrompt = text;
    } else if ([taskType isEqualToString:@"calc_data_process"]) {
        NSString *cellRange = [context[@"cellRange"] isKindOfClass:[NSString class]]
            ? [context[@"cellRange"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSString *cellData = [context[@"cellData"] isKindOfClass:[NSString class]]
            ? context[@"cellData"] : @"";
        systemPrompt = [NSString stringWithFormat:
            @"你是电子表格数据处理专家。只返回 JSON："
             "{\"description\":\"...\",\"actions\":[{\"type\":\"set_formula|set_value|set_value_if|clear_contents|sort|filter|clear_formatting|merge_cells|bold|calculate\","
             "\"range\":\"A1:C10\",\"value\":\"...\",\"operator\":\"greater|greater_equal|less|less_equal|equal|not_equal\",\"compareValue\":\"...\",\"ascending\":true}]}。\n"
             "条件替换必须使用 set_value_if，例如“C列大于5%的改成7%”返回 {\"type\":\"set_value_if\",\"range\":\"C2:C5\",\"operator\":\"greater\",\"compareValue\":\"5%\",\"value\":\"7%\"}。"
             "严禁生成引用目标单元格自身的公式（例如向 C2 写入 =IF(C2>5%;7%;C2)），这会产生 Err:522 循环引用。\n"
             "清除或删除数据必须使用 clear_contents，不能用 clear_formatting，也不能删除行列。\n"
             "例如删除 B 列所有数据：{\"description\":\"清除 B 列内容，保留格式\",\"actions\":[{\"type\":\"clear_contents\",\"range\":\"B1:B1048576\"}]}。\n"
             "每个动作必须明确 range。清除整列保持完整范围。生成数据与公式仅限实际相关数据行，每次最多 1000 个单元格；不得把整列选区直接变成 B1:B1048576 等百万行写入。先参考已用区域与数据样本确定行数；无法确定对应数据或计算规则时返回 actions:[] 并在 description 中文说明缺少信息，不得擅自生成序号或默认值。\n"
             "选中范围：%@\n数据样本：\n%@\n不要 Markdown 代码块。",
            cellRange.length > 0 ? cellRange : @"未知",
            cellData.length > 0 ? cellData : @"（无数据）"];
        userPrompt = text;
    } else if ([taskType isEqualToString:@"calc_chart"]) {
        NSString *cellRange = [context[@"cellRange"] isKindOfClass:[NSString class]]
            ? [context[@"cellRange"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSString *cellData = [context[@"cellData"] isKindOfClass:[NSString class]]
            ? context[@"cellData"] : @"";
        systemPrompt = [NSString stringWithFormat:
            @"你是 Calc 图表专家。只返回一个 JSON 对象，不要 Markdown，不要英文句子。\n"
             "给人看的 summary 和 title 必须是中文。JSON 键名保持英文。\n"
             "格式：{\"summary\":\"用一句中文说明这张图\",\"preprocess\":[],"
             "\"chart\":{\"dataRange\":\"与选中范围一致\",\"chartType\":\"pie|bar|column|line\",\"title\":\"中文标题\"}}\n"
             "dataRange 必须使用下面给出的选中范围，不要改成别的示例。\n"
             "选中范围：%@\n数据样本：\n%@",
            cellRange.length > 0 ? cellRange : @"未知",
            cellData.length > 0 ? cellData : @"（无数据）"];
        userPrompt = text;
    } else if ([taskType isEqualToString:@"calc_new_table"]) {
        systemPrompt =
            @"你是电子表格数据生成助手。只返回纯 JSON："
             "{\"columns\":[\"列1\",\"列2\"],\"data\":[[\"a\",1],[\"b\",2]]}。"
             "至少 8 行，不要 Markdown 代码块。";
        userPrompt = text.length > 0 ? text : @"生成一份示例数据表";
    } else if ([taskType isEqualToString:@"polish"]) {
        NSString *style = context[@"polishStyle"] ?: @"quick";
        NSDictionary *styles = @{
            @"formal": @[@"更正式、更书面化，使用规范用语，避免口语表达", @"更正式"],
            @"lively": @[@"更活泼生动，语气轻松有活力，增强感染力", @"更活泼"],
            @"party_govt": @[@"党政公文风格，用语规范严谨，符合党政机关行文习惯", @"党政风"],
            @"colloquial": @[@"更口语化，贴近日常交流，自然亲切", @"口语化"],
            @"academic": @[@"更学术化，用词严谨准确，逻辑清晰，符合学术写作规范", @"更学术"],
            @"internet": @[@"网络话术风格，生动有趣，适当使用网络流行表达", @"网络话术"],
            @"quick": @[@"快速润色，修正语病、提升流畅度，保持原意", @"快速润色"],
        };
        NSArray *styleData = styles[style] ?: styles[@"quick"];
        systemPrompt = [NSString stringWithFormat:
            @"你是中文文案润色专家，请将用户提供的文案润色得%@。只返回润色后的全文。",
            styleData[0]];
        userPrompt = [NSString stringWithFormat:@"请将以下文案润色成%@风格：\n\n---\n%@\n---",
                       styleData[1], text];
    } else if ([taskType isEqualToString:@"translate"]) {
        NSString *source = context[@"sourceLang"] ?: @"auto";
        NSString *target = context[@"targetLang"] ?: @"zh";
        NSDictionary *labels = @{
            @"zh": @"中文", @"en": @"英文", @"ja": @"日文", @"ko": @"韩文",
            @"fr": @"法文", @"de": @"德文", @"es": @"西班牙文", @"ru": @"俄文",
        };
        NSString *targetLabel = labels[target] ?: @"目标语言";
        if ([source isEqualToString:@"auto"]) {
            systemPrompt = [NSString stringWithFormat:
                @"你是专业翻译，请自动识别用户提供的文本语言，并将其翻译成%@，自然流畅、准确传达原意。只返回译文。",
                targetLabel];
        } else {
            NSString *sourceLabel = labels[source] ?: @"指定语言";
            systemPrompt = [NSString stringWithFormat:
                @"你是专业翻译，请将用户提供的%@文本翻译成%@，自然流畅、准确传达原意。只返回译文。",
                sourceLabel, targetLabel];
        }
        userPrompt = [NSString stringWithFormat:@"请将以下文本翻译成%@：\n\n---\n%@\n---",
                       targetLabel, text];
    } else if ([taskType isEqualToString:@"expand"]) {
        systemPrompt = @"你是中文文案扩写专家，请将用户提供的文本扩展得更详细丰富，增加细节、例证和论述。只返回扩写后的全文。";
        userPrompt = [self promptWithText:text prefix:@"请将以下内容扩展得更详细丰富：" context:context];
    } else if ([taskType isEqualToString:@"condense"]) {
        systemPrompt = @"你是中文文案缩写专家，请压缩用户提供的文本，保留关键信息，去除冗余，缩减至原长度的一半左右。只返回缩写后的全文。";
        userPrompt = [self promptWithText:text prefix:@"请压缩以下文本，保留关键信息：" context:context];
    } else if ([taskType isEqualToString:@"rewrite"]) {
        systemPrompt = @"You are a versatile Chinese writer. Rewrite in a fresh way while preserving original meaning.";
        userPrompt = [self promptWithText:text prefix:@"请用不同的表达方式和句式重写以下内容，保持原意不变：" context:context];
    } else if ([taskType isEqualToString:@"continue"]) {
        systemPrompt = @"你是中文写作续写助手。只续写用户文本末尾之后的内容，不要复述、改写或总结已有内容。先承接最后一句未完成的意思，再自然展开；严格保持原文的人称、时态、语气、文体、事实和术语。不得编造与原文冲突的事实。续写一至三个自然段，完成当前意思后自然收束并停止，不无限展开；不要强行转入无关话题。只输出新增正文，不加标题、说明或引号。";
        userPrompt = [NSString stringWithFormat:@"请从下文的准确结尾处继续写作。不要重复分隔线或前文；只返回可直接接在原文后面的新增内容。\n\n【原文】\n%@\n【续写起点：紧接原文最后一个字符之后】", text];
    } else if ([taskType isEqualToString:@"summarize"]) {
        systemPrompt = @"You are a concise summarizer. Extract key points precisely. Return only the summary.";
        userPrompt = [NSString stringWithFormat:@"请用简洁的语言概括以下内容的核心要点：\n\n---\n%@\n---", text];
    } else if ([taskType isEqualToString:@"outline"]) {
        NSString *typeKey = [context[@"outlineType"] isKindOfClass:[NSString class]]
            ? context[@"outlineType"] : @"general";
        NSDictionary *typeLabels = @{
            @"paper": @"学术论文",
            @"report": @"工作报告",
            @"speech": @"演讲稿",
            @"event": @"活动策划",
            @"general": @"通用文档",
        };
        NSString *typeLabel = typeLabels[typeKey] ?: @"通用文档";
        NSString *requirement = [context[@"requirement"] isKindOfClass:[NSString class]]
            ? [context[@"requirement"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        if ([typeKey isEqualToString:@"meeting"] || [typeKey isEqualToString:@"summary"]) {
            typeLabel = [typeKey isEqualToString:@"meeting"] ? @"会议纪要" : @"工作总结";
            NSString *outlineTemplate = [self outlineTemplateForType:typeKey];
            systemPrompt = [NSString stringWithFormat:
                @"你是办公文档大纲助手。请按下列模板生成可直接使用的大纲，结合用户提供的信息完善相关条目。只输出大纲。不得推测或编造未提供的事实；缺少的信息请原样标注为「待补充」。\n\n%@", outlineTemplate];
        } else if ([typeKey isEqualToString:@"general"]) {
            NSString *outlineTemplate = [self outlineTemplateForType:@"general"];
            systemPrompt = [NSString stringWithFormat:
                @"你是办公文档大纲助手。请按下列通用模板生成大纲，并结合用户提供的信息完善条目。只输出大纲。不得推测或编造未提供的事实；缺少的信息请标注为「待补充」。\n\n%@", outlineTemplate];
        } else {
            systemPrompt = [NSString stringWithFormat:
                @"你是专业的大纲生成助手。请根据用户提供的文档类型、参考内容和补充说明，为【%@】生成一份结构清晰、层次分明的大纲。\n\n"
                 "要求：\n"
                 "1. 使用中文编号：一级用「一、二、三…」，二级用「1. 2. 3.」，三级用「(1) (2) (3)」\n"
                 "2. 每个一级标题下给出必要的二级要点，三级按需展开\n"
                 "3. 标题简洁明确，要点可附一句简要说明\n"
                 "4. 覆盖该类型文档的完整结构（如论文含摘要/引言/方法/结果/结论）\n"
                 "5. 只输出大纲本身，不要输出前言、解释或额外说明。不得编造参考内容中没有的事实；缺失字段标注为「待补充」。", typeLabel];
        }
        NSMutableString *prompt = [NSMutableString stringWithFormat:@"请生成一份【%@】大纲。", typeLabel];
        if (text.length > 0) {
            [prompt appendFormat:@"\n\n参考内容：\n%@\n", text];
        }
        if (requirement.length > 0) {
            [prompt appendFormat:@"\n补充说明：%@\n", requirement];
        }
        [prompt appendString:@"\n请直接输出大纲；不得加入输入中没有的事实，缺少的信息标注为「待补充」。"];
        userPrompt = prompt;
    } else if ([taskType isEqualToString:@"article_generate"]) {
        NSString *templateKey = [context[@"template"] isKindOfClass:[NSString class]]
            ? context[@"template"] : @"";
        NSDictionary *tpl = [self articleTemplateForKey:templateKey];
        if (tpl == nil) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai"
                                             code:2
                                         userInfo:@{NSLocalizedDescriptionKey: @"Unknown article template"}];
            }
            return nil;
        }
        NSArray *values = [context[@"variables"] isKindOfClass:[NSArray class]]
            ? context[@"variables"] : @[];
        NSArray *hints = tpl[@"hints"];
        NSMutableString *prompt =
            [NSMutableString stringWithString:tpl[@"promptTemplate"]];
        for (NSUInteger i = 0; i < hints.count; i++) {
            NSString *placeholder =
                [NSString stringWithFormat:@"{变量%lu}", (unsigned long)(i + 1)];
            NSString *value = @"";
            if (i < values.count && [values[i] isKindOfClass:[NSString class]]) {
                value = [values[i] stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
            if (value.length == 0) {
                value = hints[i];
            }
            [prompt replaceOccurrencesOfString:placeholder
                                    withString:value
                                       options:0
                                         range:NSMakeRange(0, prompt.length)];
        }
        systemPrompt = [NSString stringWithFormat:
            @"你是中文文案写作专家，请根据用户提供的要素撰写一份规范、得体的%@。"
             "只输出正文内容，不要输出解释或标题前缀。",
            tpl[@"subTypeLabel"]];
        userPrompt = prompt;
    } else if ([taskType isEqualToString:@"create_document"]) {
        NSString *docType = [context[@"docType"] isKindOfClass:[NSString class]]
            ? context[@"docType"] : @"writer";
        NSString *pageCount = [context[@"pageCount"] isKindOfClass:[NSString class]]
            ? [context[@"pageCount"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSString *audience = [context[@"audience"] isKindOfClass:[NSString class]]
            ? [context[@"audience"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        NSMutableString *sys = [NSMutableString stringWithString:
            @"你是办公文档写作助手。根据用户给出的主题生成一份结构完整、内容翔实的文档。\n"
             "只返回文档正文内容，不要包含任何解释、前言或 Markdown 代码块标记。\n"];
        if ([docType isEqualToString:@"calc"]) {
            [sys appendString:@"用户需要的是表格类文档：用清晰的表格(如 Markdown 表格)组织数据。\n"];
        } else if ([docType isEqualToString:@"impress"]) {
            [sys appendString:@"用户需要的是演示文稿：按幻灯片结构组织内容，用「## 第N页」分隔每一页。\n"];
        }
        if (pageCount.length > 0) {
            [sys appendFormat:@"文档篇幅控制在约 %@ 页。\n", pageCount];
        }
        if (audience.length > 0) {
            [sys appendFormat:@"目标读者：%@。\n", audience];
        }
        systemPrompt = sys;
        userPrompt = [NSString stringWithFormat:@"文档主题：%@", text];
    } else if ([taskType isEqualToString:@"typeset"]) {
        NSString *typesetType = [context[@"typesetType"] isKindOfClass:[NSString class]]
            ? context[@"typesetType"] : @"general";
        NSString *typesetVersion = [context[@"typesetVersion"] isKindOfClass:[NSString class]]
            ? context[@"typesetVersion"] : @"v1";
        BOOL paragraphMode = [context[@"paragraphMode"] boolValue];
        NSDictionary *prompts = nil;
        if (paragraphMode) {
            prompts = [self typesetParagraphPromptsForType:typesetType paragraphText:text];
        } else if ([typesetVersion isEqualToString:@"v2"]) {
            prompts = [self typesetV2PromptsForType:typesetType fullText:text];
        } else {
            prompts = [self typesetPromptsForType:typesetType fullText:text];
        }
        systemPrompt = prompts[@"system"];
        userPrompt = prompts[@"user"];
    } else if ([taskType isEqualToString:@"impress_outline"]) {
        NSString *inputType = [context[@"inputType"] isKindOfClass:[NSString class]]
            ? context[@"inputType"] : @"quick";
        NSString *userInput = [context[@"userInput"] isKindOfClass:[NSString class]]
            ? [context[@"userInput"] stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] : text;
        NSInteger pageRange = [context[@"pageRange"] respondsToSelector:@selector(integerValue)]
            ? [context[@"pageRange"] integerValue] : 10;
        if (pageRange <= 0) {
            pageRange = 10;
        }
        NSString *audience = [context[@"audience"] isKindOfClass:[NSString class]]
            ? context[@"audience"] : @"大众";
        NSString *style = [context[@"style"] isKindOfClass:[NSString class]]
            ? context[@"style"] : @"通用";
        NSDictionary *prompts = [self impressOutlinePromptsForInputType:inputType
                                                             userInput:userInput
                                                             pageRange:pageRange
                                                              audience:audience
                                                                 style:style];
        systemPrompt = prompts[@"system"];
        if ([context[@"compactOutline"] boolValue]) {
            systemPrompt = [systemPrompt stringByAppendingString:@"\n上一次结果未形成完整JSON。请重新生成完整大纲，只返回一个JSON对象。每页title不超过20字、content不超过40字；只列要点，不展开正文，不输出思考过程或代码块。必须完整闭合slides数组及根对象。"];
        }
        userPrompt = prompts[@"user"];
        if (userPrompt.length == 0) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai"
                                             code:1
                                         userInfo:@{NSLocalizedDescriptionKey: @"Request text is empty"}];
            }
            return nil;
        }
    } else if ([taskType isEqualToString:@"impress_generate"]) {
        NSDictionary *prompts = [self impressGeneratePromptsForContext:context];
        systemPrompt = prompts[@"system"];
        userPrompt = prompts[@"user"];
    } else if ([taskType isEqualToString:@"text_extract"]) {
        systemPrompt =
            @"你是文字识别专家。请识别并提取图片中的所有文字，保持原始排版和段落结构，只返回提取的文字内容，不要添加解释。";
        userPrompt = @"请识别这张图片中的所有文字并提取出来：";
    } else if (error != NULL) {
        *error = [NSError errorWithDomain:@"com.xunlong.xloffice.ai"
                                     code:2
                                 userInfo:@{NSLocalizedDescriptionKey: @"Unsupported AI taskType"}];
        return nil;
    }

    NSMutableArray *messages = [NSMutableArray arrayWithObject:
        @{@"role": @"system", @"content": systemPrompt ?: @""}];
    NSArray *history = [payload[@"history"] isKindOfClass:[NSArray class]]
        ? payload[@"history"] : @[];
    for (NSDictionary *item in history) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSString *role = [item[@"role"] isKindOfClass:[NSString class]] ? item[@"role"] : @"";
        NSString *content = [item[@"content"] isKindOfClass:[NSString class]]
            ? item[@"content"] : @"";
        if (([role isEqualToString:@"user"] || [role isEqualToString:@"assistant"])
            && content.length > 0) {
            [messages addObject:@{@"role": role, @"content": content}];
        }
    }
    NSArray *images = [payload[@"images"] isKindOfClass:[NSArray class]]
        ? payload[@"images"] : nil;
    NSMutableArray *imageParts = nil;
    for (id rawImage in images) {
        if (![rawImage isKindOfClass:[NSString class]]
            || ((NSString *)rawImage).length == 0) {
            continue;
        }
        if (imageParts == nil) {
            imageParts = [[NSMutableArray alloc] init];
        }
        [imageParts addObject:@{
            @"type": @"image_url",
            @"image_url": @{
                @"url": [@"data:image/png;base64," stringByAppendingString:rawImage],
            },
        }];
    }
    id userContent = @{@"role": @"user", @"content": userPrompt ?: @""};
    if (imageParts != nil) {
        NSMutableArray *contentParts = [[NSMutableArray alloc] init];
        [contentParts addObject:@{@"type": @"text", @"text": userPrompt ?: @""}];
        [contentParts addObjectsFromArray:imageParts];
        userContent = @{@"role": @"user", @"content": contentParts};
    }
    [messages addObject:userContent];
    return messages;
}

- (NSUInteger)unicodeCodePointCount:(NSString *)text {
    NSUInteger count = 0;
    for (NSUInteger index = 0; index < text.length; count++) {
        unichar first = [text characterAtIndex:index++];
        if (CFStringIsSurrogateHighCharacter(first) && index < text.length &&
            CFStringIsSurrogateLowCharacter([text characterAtIndex:index])) {
            index++;
        }
    }
    return count;
}


- (NSString *)outlineTemplateForType:(NSString *)outlineType {
    if ([outlineType isEqualToString:@"meeting"]) {
        return @"一、会议信息\n1. 会议主题：待补充\n2. 时间与地点：待补充\n3. 参会人员：待补充\n\n二、议题\n1. 议题一：待补充\n2. 议题二：待补充\n\n三、讨论内容\n1. 主要观点：待补充\n2. 讨论要点：待补充\n\n四、会议决定\n1. 决议事项：待补充\n\n五、待办事项\n1. 事项、负责人及完成时间：待补充";
    }
    if ([outlineType isEqualToString:@"summary"]) {
        return @"一、工作概述\n1. 工作目标与范围：待补充\n\n二、工作完成情况\n1. 重点工作：待补充\n2. 进度与完成情况：待补充\n\n三、主要成果\n1. 成果与成效：待补充\n\n四、问题与改进\n1. 存在问题：待补充\n2. 改进措施：待补充\n\n五、下一步计划\n1. 后续重点与安排：待补充";
    }
    return @"一、主题\n1. 核心主题：待补充\n\n二、背景\n1. 背景与目的：待补充\n\n三、主要内容\n1. 主要内容一：待补充\n2. 主要内容二：待补充\n\n四、结论\n1. 结论与后续安排：待补充";
}

- (NSArray<NSString *> *)typesetSectionKeysForType:(NSString *)typesetType {
    if ([typesetType isEqualToString:@"paper"]) {
        return @[@"title", @"abstract", @"keywords", @"introduction", @"heading1", @"heading2",
                 @"heading3", @"body", @"conclusion_body", @"ack_body"];
    }
    if ([typesetType isEqualToString:@"gov"]) {
        return @[@"recipient", @"body", @"signature_org", @"signature_date", @"notes"];
    }
    if ([typesetType isEqualToString:@"contract"]) {
        return @[@"title", @"contract_number", @"party_a", @"party_a_id", @"party_b", @"party_b_id",
                 @"preamble", @"clause_title", @"clause_subtitle", @"clause_body"];
    }
    return @[@"title", @"heading1", @"heading2", @"heading3", @"body"];
}

- (NSDictionary *)impressOutlinePromptsForInputType:(NSString *)inputType
                                         userInput:(NSString *)userInput
                                         pageRange:(NSInteger)pageRange
                                          audience:(NSString *)audience
                                             style:(NSString *)style {
    NSString *inputLabel = @"大纲";
    if ([inputType isEqualToString:@"quick"]) {
        inputLabel = @"主题";
    } else if ([inputType isEqualToString:@"document"]) {
        inputLabel = @"文档内容";
    }
    NSString *systemPrompt = [NSString stringWithFormat:
        @"你是一个专业PPT大纲生成助手。根据用户提供的%@、页数范围、听众类型和风格，生成结构化JSON大纲。\n\n"
         "输出格式要求（严格JSON，不要额外文字）：\n"
         "{\n"
         "  \"slides\": [\n"
         "    {\"page\": 1, \"type\": \"cover\", \"title\": \"标题\", \"content\": \"副标题/附加信息\"},\n"
         "    {\"page\": 2, \"type\": \"toc\", \"title\": \"目录\", \"content\": \"1. XX\\n2. XX\\n3. XX\"},\n"
         "    {\"page\": 3, \"type\": \"section_divider\", \"title\": \"第一章标题\", \"content\": \"本章概述（1-2句）\"},\n"
         "    {\"page\": 4, \"type\": \"section\", \"title\": \"章节标题\", \"content\": \"• 要点1\\n• 要点2\"},\n"
         "    {\"page\": \"N\", \"type\": \"end\", \"title\": \"谢谢\", \"content\": \"结束语\"}\n"
         "  ]\n"
         "}\n\n"
         "type枚举：cover(封面)、toc(目录)、section_divider(章节分割页)、section(章节正文)、end(结尾)\n"
         "title 和 content 的值必须用英文双引号包住，不能输出缺少引号的字段值。\n"
         "content 必须是字符串，不能输出数组。\n"
         "每章结构：先一条 section_divider（title=章名，content=本章概述），再一条或多条 section（正文页）\n"
         "title: 每页标题（简洁有力）\n"
         "content: 内容要点（Markdown格式，用•开头的列表）\n"
         "页数不超过%ld页\n"
         "风格：%@\n"
         "听众：%@",
        inputLabel, (long)pageRange, style ?: @"通用", audience ?: @"大众"];
    NSString *userPrompt = nil;
    if ([inputType isEqualToString:@"quick"]) {
        userPrompt = [NSString stringWithFormat:@"请为主题生成PPT大纲：\n%@", userInput ?: @""];
    } else if ([inputType isEqualToString:@"document"]) {
        userPrompt = [NSString stringWithFormat:@"请根据以下文档内容生成PPT大纲：\n%@", userInput ?: @""];
    } else {
        userPrompt = [NSString stringWithFormat:@"请根据以下大纲整理为PPT结构：\n%@", userInput ?: @""];
    }
    return @{@"system": systemPrompt, @"user": userPrompt};
}

- (NSDictionary *)impressGeneratePromptsForContext:(NSDictionary *)context {
    NSString *templateId = [context[@"templateId"] isKindOfClass:[NSString class]]
        ? context[@"templateId"] : @"";
    NSInteger batchIndex = [context[@"batchIndex"] respondsToSelector:@selector(integerValue)]
        ? [context[@"batchIndex"] integerValue] : 0;
    NSInteger totalBatches = [context[@"totalBatches"] respondsToSelector:@selector(integerValue)]
        ? [context[@"totalBatches"] integerValue] : 1;
    if (totalBatches <= 0) {
        totalBatches = 1;
    }
    id outlineSlides = context[@"outlineSlides"];
    id batchSlides = context[@"batchSlides"];
    NSString *outlineJson = @"";
    NSString *batchJson = @"";
    if ([NSJSONSerialization isValidJSONObject:outlineSlides]) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:outlineSlides options:NSJSONWritingPrettyPrinted error:nil];
        if (data) {
            outlineJson = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        }
    } else if ([outlineSlides isKindOfClass:[NSString class]]) {
        outlineJson = outlineSlides;
    }
    if ([NSJSONSerialization isValidJSONObject:batchSlides]) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:batchSlides options:NSJSONWritingPrettyPrinted error:nil];
        if (data) {
            batchJson = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        }
    } else if ([batchSlides isKindOfClass:[NSString class]]) {
        batchJson = batchSlides;
    }
    NSString *systemPrompt =
        @"你是专业PPT内容生成助手。根据用户大纲，生成当前批次的详细内容。\n\n"
         "输出格式（严格JSON，不要额外文字，不要代码块）：\n"
         "{\n"
         "  \"slides\": [\n"
         "    {\n"
         "      \"page\": 1,\n"
         "      \"type\": \"cover|toc|section_divider|section|end\",\n"
         "      \"title\": \"页面标题\",\n"
         "      \"subtitle\": \"副标题字符串\",\n"
         "      \"content_points\": [\"要点1\", \"要点2\"],\n"
         "      \"detailed_content\": [\"详细内容1\", \"详细内容2\"]\n"
         "    }\n"
         "  ]\n"
         "}\n\n"
         "要求：\n"
         "1. slides 数组长度必须恰好为 1，只输出本批次那一页\n"
         "2. subtitle 必须是字符串；无副标题时写 \"subtitle\": \"\"，禁止 \"subtitle\":, 或省略值\n"
         "3. content_points 数量必须与模板该页要点槽位一致（2/3/4 等），优先 3 或 4 个\n"
         "4. detailed_content 与 content_points 一一对应，每个要点展开1-3句详细说明\n"
         "5. 内容要丰富、专业、有深度，不要笼统空泛\n"
         "6. cover页只输出title+subtitle，content_points 和 detailed_content 用 []\n"
         "7. toc页的content_points列出目录项，detailed_content 用 []\n"
         "8. end页的content_points为致谢信息，subtitle 可为联系方式\n"
         "9. section页必须输出 section_title 与 title 相同\n"
         "10. 每个要点以换行符\\n分隔（在 JSON 字符串中用 \\n 表示）";
    NSString *userPrompt = [NSString stringWithFormat:
        @"当前批次 %ld/%ld\n模板：%@\n\n完整大纲（仅供参考，不要为其他页生成内容）：\n%@\n\n本批次必须生成的页（只输出这一页）：\n%@",
        (long)(batchIndex + 1), (long)totalBatches, templateId, outlineJson, batchJson];
    return @{@"system": systemPrompt, @"user": userPrompt};
}

- (NSDictionary *)typesetV2PromptsForType:(NSString *)typesetType fullText:(NSString *)fullText {
    NSString *text = [fullText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<NSString *> *keys = [self typesetSectionKeysForType:typesetType ?: @"general"];
    NSMutableString *sectionList = [NSMutableString string];
    for (NSString *key in keys) {
        [sectionList appendFormat:@"%@, ", key];
    }
    NSString *systemPrompt =
        @"你是专业的文档排版助手。请从用户提供的原始文档中提取内容，"
         "将原文各部分填入模板对应的分区中，以 JSON 格式返回。\n"
         "重要原则：保持原文内容不变，不要改写、扩写、缩写或润色原文。"
         "仅进行结构化拆分——把原文各部分分配到对应的模板分区。\n"
         "返回格式：{\"sections\": {\"key\": \"content\", ...}}，不要包含 markdown 代码块。";
    NSString *userPrompt = [NSString stringWithFormat:
        @"请将以下原始文档内容按模板分区进行结构化拆分，返回 JSON。"
         "不要修改原文内容，仅将各部分填入对应分区。\n\n"
         "注意：原文中的图片已标记为[图1]、[图2]等占位符，请保留这些标记。\n\n"
         "分区列表：%@\n\n原始文档内容：\n---\n%@\n---\n\n请直接返回 JSON。",
        sectionList, text];
    return @{@"system": systemPrompt, @"user": userPrompt};
}

- (NSDictionary *)typesetParagraphPromptsForType:(NSString *)typesetType paragraphText:(NSString *)paragraphText {
    NSArray<NSString *> *keys = [self typesetSectionKeysForType:typesetType ?: @"general"];
    NSMutableString *sectionList = [NSMutableString string];
    for (NSString *key in keys) {
        [sectionList appendFormat:@"%@, ", key];
    }
    NSString *systemPrompt =
        @"你是文档段落分类助手。请判断每个段落属于模板中的哪个分区。"
         "只返回 JSON 数组：[{\"paraIndex\":0,\"section\":\"body\"}, ...]，不要 markdown 代码块。";
    NSString *userPrompt = [NSString stringWithFormat:
        @"请为每个段落判断它属于模板中的哪个分区。\n\n可用分区：%@\n\n段落内容：\n---\n%@\n---",
        sectionList, paragraphText ?: @""];
    return @{@"system": systemPrompt, @"user": userPrompt};
}

- (NSDictionary *)typesetPromptsForType:(NSString *)typesetType fullText:(NSString *)fullText {
    NSString *text = [fullText stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *systemPrompt = nil;
    NSString *userPrompt = nil;

    if ([typesetType isEqualToString:@"paper"]) {
        systemPrompt =
            @"你是学术论文排版专家。你的任务是将用户提供的论文全文内容按照标准学术论文格式进行排版，并返回完整的 HTML 格式结果。\n\n"
             "排版规范：\n"
             "1. 标题层级：使用 <h1> 作为论文标题，<h2> 作为章节标题，<h3> 作为小节标题\n"
             "2. 摘要：用 <p><strong>摘要：</strong> 包裹摘要内容\n"
             "3. 关键词：用 <p><strong>关键词：</strong> 列出关键词，用顿号分隔\n"
             "4. 正文：用 <p> 包裹段落，段首不缩进\n"
             "5. 图表：用 <table> 制作表格，<caption> 作为表格标题\n"
             "6. 参考文献：用 <ol> 编号列表，每个文献用 <li> 包裹\n"
             "7. 公式：简单公式用 <sub>/<sup>，复杂公式用文本描述\n\n"
             "请只返回排版后的 HTML，不要包含任何其他说明文字或代码块标记。不要使用 CSS 样式，只用 HTML 语义化标签。";
        userPrompt = [NSString stringWithFormat:
            @"请将以下论文内容按照标准学术论文格式排版，返回完整的 HTML：\n\n---\n%@\n---\n\n请直接返回排版后的 HTML，不要包含任何其他说明文字。",
            text];
    } else if ([typesetType isEqualToString:@"gov"]) {
        systemPrompt =
            @"你是党政公文排版专家。你的任务是将用户提供的公文内容按照标准党政公文格式（GB/T 9704-2012）进行排版，并返回完整的 HTML 格式结果。\n\n"
             "排版规范：\n"
             "1. 发文机关标志：用 <div align=\"center\"><h1> 发文机关名称 </h1></div>\n"
             "2. 发文字号：用 <div align=\"center\"><p> ××发〔2026〕×号 </p></div>\n"
             "3. 标题：用 <div align=\"center\"><h2> 公文标题 </h2></div>\n"
             "4. 主送机关：用 <p><strong>×××：</strong></p>，顶格\n"
             "5. 正文：用 <p> 包裹段落，首行不缩进\n"
             "6. 附件说明：用 <p> 附件：1.××× </p>\n"
             "7. 发文机关署名：用 <div align=\"right\"><p> ×××局 </p></div>\n"
             "8. 成文日期：用 <div align=\"right\"><p> 2026年6月18日 </p></div>\n"
             "9. 版记：用分隔线 <hr>，抄送用 <p>\n\n"
             "请只返回排版后的 HTML，不要使用 CSS，只用 HTML 属性（align, font size）和语义化标签。";
        userPrompt = [NSString stringWithFormat:
            @"请按照标准党政公文格式排版以下内容，返回完整的 HTML：\n\n---\n%@\n---\n\n请直接返回排版后的 HTML。",
            text];
    } else if ([typesetType isEqualToString:@"contract"]) {
        systemPrompt =
            @"你是合同协议排版专家。你的任务是将用户提供的合同内容按照标准合同格式进行排版，并返回完整的 HTML 格式结果。\n\n"
             "排版规范：\n"
             "1. 合同标题：用 <h1> 合同名称 </h1>，居中\n"
             "2. 合同编号：用 <p> 合同编号：××× </p>\n"
             "3. 甲乙双方：用 <p> 甲方：××× </p> 和 <p> 乙方：××× </p>\n"
             "4. 日期地点：用 <p> 签订日期：×××年××月××日 </p> 和 <p> 签订地点：××× </p>\n"
             "5. 条款标题：用 <h3> 第一条 ××× </h3>，或用 <ol> 编号列表\n"
             "6. 条款内容：用 <p> 包裹每一条款内容\n"
             "7. 子项：用 <ul> 或 <ol> 列表\n"
             "8. 签名区：用 <hr> 分隔，然后用 <div align=\"right\"><p> 甲方（签字）：_________ </p></div>\n\n"
             "请只返回排版后的 HTML，不使用 CSS。";
        userPrompt = [NSString stringWithFormat:
            @"请按照合同协议标准格式排版以下内容，返回完整的 HTML：\n\n---\n%@\n---\n\n请直接返回排版后的 HTML。",
            text];
    } else {
        systemPrompt =
            @"你是通用文档排版专家。你的任务是将用户提供的文档内容进行清晰的格式化排版，并返回完整的 HTML 格式结果。\n\n"
             "排版原则：\n"
             "1. 自动识别标题层级，将短小且独立的行设为 <h2> 或 <h3>\n"
             "2. 正常段落用 <p>\n"
             "3. 列表项用 <ul> 或 <ol>\n"
             "4. 表格用 <table>\n"
             "5. 强调内容用 <strong> 或 <em>\n"
             "6. 保持原有内容顺序，不增删内容\n"
             "7. 使文档结构清晰、易于阅读\n\n"
             "请只返回排版后的 HTML，不使用 CSS。";
        userPrompt = [NSString stringWithFormat:
            @"请对以下内容进行清晰的格式化排版，返回完整的 HTML：\n\n---\n%@\n---\n\n请直接返回排版后的 HTML。",
            text];
    }

    return @{@"system": systemPrompt ?: @"", @"user": userPrompt ?: @""};
}

- (NSString *)promptWithText:(NSString *)text
                       prefix:(NSString *)prefix
                      context:(NSDictionary *)context {
    NSMutableString *prompt = [NSMutableString stringWithFormat:@"%@\n\n---\n%@\n---", prefix, text];
    NSString *requirement = [context[@"requirement"] isKindOfClass:[NSString class]]
        ? [context[@"requirement"] stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (requirement.length > 0) {
        [prompt appendFormat:@"\n\n额外要求：%@", requirement];
    }
    return prompt;
}

- (NSDictionary *)articleTemplateForKey:(NSString *)key {
    static NSDictionary *templates = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        templates = @{
            @"general_notice": @{
                @"subTypeLabel": @"通用通知",
                @"promptTemplate":
                    @"请撰写一则通知，通知的主要内容为{变量1}，通知时间是{变量2}。",
                @"hints": @[@"公司今晚聚餐", @"2025年01月01日"],
            },
            @"meeting_notice": @{
                @"subTypeLabel": @"会议通知",
                @"promptTemplate":
                    @"请撰写一则会议通知，通知的主要内容为{变量1}，会议时间是{变量2}，参会人员包括{变量3}。",
                @"hints": @[@"2025年研发计划", @"2025年01月01日 17:00", @"软件研发人员"],
            },
            @"holiday_notice": @{
                @"subTypeLabel": @"放假通知",
                @"promptTemplate":
                    @"请撰写一则放假通知，假期名称为{变量1}，接收方是{变量2}，发送方是{变量3}，放假时间是{变量4}。",
                @"hints": @[@"元旦节", @"全体员工", @"橙子云计算（深圳）有限公司", @"2025年01月01日"],
            },
            @"interview_notice": @{
                @"subTypeLabel": @"面试通知",
                @"promptTemplate":
                    @"请撰写一则面试通知，面试人员是{变量1}，面试时间为{变量2}，面试地点是{变量3}，面试单位为{变量4}。",
                @"hints": @[@"小王", @"2025年01月01日 17:00", @"名优大厦A座1区101", @"橙子云计算"],
            },
            @"activity_notice": @{
                @"subTypeLabel": @"活动通知",
                @"promptTemplate":
                    @"请撰写一则活动通知，活动主题是{变量1}，活动时间是{变量2}，活动地点为{变量3}。",
                @"hints": @[@"员工羽毛球大赛", @"2025年01月01日 17:00", @"羽毛球馆"],
            },
            @"training_notice": @{
                @"subTypeLabel": @"培训通知",
                @"promptTemplate":
                    @"请撰写一则培训通知，培训主要内容为{变量1}，培训人员是{变量2}，培训日期是{变量3}。",
                @"hints": @[@"如何使用AI Office提效", @"全体员工", @"2025年01月01日 17:00"],
            },
            @"general_apply": @{
                @"subTypeLabel": @"通用申请",
                @"promptTemplate":
                    @"请撰写一则申请，申请人是{变量1}，申请事项是{变量2}，申请时间是{变量3}。",
                @"hints": @[@"小王", @"外出参加会议", @"2025年01月01日"],
            },
            @"leave_apply": @{
                @"subTypeLabel": @"请假申请",
                @"promptTemplate":
                    @"请撰写一则请假条，请假人为{变量1}，请假原因是{变量2}，请假天数为{变量3}，请假起始日期是{变量4}。",
                @"hints": @[@"小王", @"身体不适", @"3天", @"2025年01月01日"],
            },
            @"resign_apply": @{
                @"subTypeLabel": @"离职申请",
                @"promptTemplate":
                    @"请撰写一则离职申请，申请人是{变量1}，离职原因是{变量2}，离职时间是{变量3}。",
                @"hints": @[@"小王", @"身体长期不适", @"2025年01月01日"],
            },
            @"general_cert": @{
                @"subTypeLabel": @"通用证明",
                @"promptTemplate":
                    @"请撰写一则证明，被证明人是{变量1}，证明主要内容是{变量2}，证明单位为{变量3}，证明时间是{变量4}。",
                @"hints": @[@"小王", @"小王是公司的员工", @"橙子云计算（深圳）有限公司", @"2025年01月01日"],
            },
            @"work_cert": @{
                @"subTypeLabel": @"工作证明",
                @"promptTemplate":
                    @"请撰写一则工作证明，被证明人是{变量1}，工作时间是{变量2}，工作单位是{变量3}，工作岗位是{变量4}。",
                @"hints": @[@"小王", @"2020年01月01日至2025年01月01日", @"橙子云计算（深圳）有限公司", @"软件研发工程师"],
            },
            @"income_cert": @{
                @"subTypeLabel": @"收入证明",
                @"promptTemplate":
                    @"请撰写一则收入证明，被证明人是{变量1}，收入为{变量2}，工作单位是{变量3}，工作岗位是{变量4}。",
                @"hints": @[@"小王", @"年收入10万元", @"橙子云计算（深圳）有限公司", @"软件研发工程师"],
            },
            @"resign_cert": @{
                @"subTypeLabel": @"离职证明",
                @"promptTemplate":
                    @"请撰写一则离职证明，被证明人是{变量1}，离职原因为{变量2}，离职时间是{变量3}，证明单位为{变量4}，证明时间是{变量5}。",
                @"hints": @[@"小王", @"员工个人原因", @"2025年01月01日", @"橙子云计算（深圳）有限公司", @"2025年01月01日"],
            },
            @"xiaohongshu": @{
                @"subTypeLabel": @"小红书种草文",
                @"promptTemplate":
                    @"请撰写一篇小红书种草文，种草对象是{变量1}，目标受众是{变量2}，核心卖点是{变量3}，文章长度{变量4}，使用{变量5}的文案风格，",
                @"hints": @[@"最新复古游戏掌机", @"喜欢游戏机的年轻人", @"畅玩复古游戏", @"500字左右", @"幽默风趣"],
            },
            @"ad_soft": @{
                @"subTypeLabel": @"产品广告软文",
                @"promptTemplate":
                    @"请撰写一篇产品广告软文，产品名称是{变量1}，品牌是{变量2}，核心卖点是{变量3}，目标受众是{变量4}，投放平台是{变量5}，营销节点是{变量6}，文案风格是{变量7}",
                @"hints": @[@"最新复古游戏掌机", @"香橙派", @"畅玩复古游戏", @"爱玩游戏的年轻人", @"微博", @"情人节", @"幽默风趣"],
            },
            @"douyin_script": @{
                @"subTypeLabel": @"抖音视频脚本",
                @"promptTemplate":
                    @"请撰写一篇抖音视频脚本，视频的主题内容是{变量1}，目标受众是{变量2}，视频风格是{变量3}，视频时长是{变量4}",
                @"hints": @[@"旅游攻略", @"旅游爱好者", @"搞笑幽默", @"三分钟左右"],
            },
        };
    });
    return templates[key];
}

- (void)startLocalRequestWithMessages:(NSArray *)messages
                               taskType:(NSString *)taskType
                              requestId:(NSString *)requestId
                     documentSessionId:(NSString *)documentSessionId
                                   emit:(AIServiceEventEmitter)emit {
    LocalModelStore *store = [LocalModelStore shared];
    LocalModelCatalogEntry *installed = [store installedEntry];
    if (installed == nil || ![store isEnabled]) {
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"local_not_ready", @"message": @"本地模型未安装或未启用"}
                   emitter:emit];
        return;
    }

    AIServiceLocalSlot *slot = [[AIServiceLocalSlot alloc] init];
    slot.requestId = requestId;
    slot.documentSessionId = documentSessionId;
    slot.emitter = [emit copy];
    slot.fullText = [NSMutableString string];
    self.localSlotsById[requestId] = slot;

    [self emitType:@"ai.state"
          requestId:requestId
       documentSessionId:documentSessionId
              payload:@{@"state": @"loading"}
               emitter:emit];

    NSURL *modelURL = [store installedModelFileURL];
    if (modelURL == nil) {
        [self emitType:@"ai.error"
              requestId:requestId
           documentSessionId:documentSessionId
                  payload:@{@"code": @"local_not_ready", @"message": @"本地模型文件不存在"}
                   emitter:emit];
        [self.localSlotsById removeObjectForKey:requestId];
        return;
    }
    LocalInferenceParams *params = [LocalInferenceParams fromDevice];
    LocalInferenceEngine *engine = [LocalInferenceEngine shared];
    BOOL multiTurn = [AiBackendRouter isMultiTurnTask:taskType];

    __weak __typeof(self) weakSelf = self;
    void (^runGenerate)(void) = ^{
        [engine generateWithRequestId:requestId
                             messages:messages
                            multiTurn:multiTurn
                               params:params
                              onToken:^(NSString *token) {
            AIServiceLocalSlot *active = weakSelf.localSlotsById[requestId];
            if (active == nil) {
                return;
            }
            [active.fullText appendString:token];
            [weakSelf emitType:@"ai.state"
                      requestId:requestId
               documentSessionId:documentSessionId
                      payload:@{@"state": @"streaming"}
                       emitter:active.emitter];
            [weakSelf emitType:@"ai.stream"
                      requestId:requestId
               documentSessionId:documentSessionId
                      payload:@{@"state": @"streaming", @"delta": token}
                       emitter:active.emitter];
        } onComplete:^(NSString *fullText, NSTimeInterval ttftMs, float tokensPerSecond) {
            AIServiceLocalSlot *active = weakSelf.localSlotsById[requestId];
            if (active == nil) {
                return;
            }
            NSString *text = fullText.length > 0 ? fullText : active.fullText;
            [weakSelf emitType:@"ai.done"
                      requestId:requestId
               documentSessionId:documentSessionId
                      payload:@{@"state": @"ready", @"fullText": text ?: @""}
                       emitter:active.emitter];
            [weakSelf.localSlotsById removeObjectForKey:requestId];
        } onError:^(NSString *code, NSString *message) {
            AIServiceLocalSlot *active = weakSelf.localSlotsById[requestId];
            if (active == nil) {
                return;
            }
            [weakSelf emitType:@"ai.error"
                      requestId:requestId
               documentSessionId:documentSessionId
                      payload:@{@"code": code ?: @"local_infer_fail", @"message": message ?: @""}
                       emitter:active.emitter];
            [weakSelf.localSlotsById removeObjectForKey:requestId];
        }];
    };

    if ([engine isModelLoaded]) {
        runGenerate();
        return;
    }

    [engine loadModelAtPath:modelURL.path params:params completion:^(BOOL success, NSString *message) {
        if (!success) {
            [weakSelf emitType:@"ai.error"
                      requestId:requestId
               documentSessionId:documentSessionId
                      payload:@{@"code": @"local_load_fail", @"message": message ?: @"模型加载失败"}
                       emitter:emit];
            [weakSelf.localSlotsById removeObjectForKey:requestId];
            return;
        }
        runGenerate();
    }];
}

@end

// vim:set shiftwidth=4 softtabstop=4 expandtab:
