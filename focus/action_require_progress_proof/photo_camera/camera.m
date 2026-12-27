// Focus Proof Camera: the camera window the proof panel opens to take a photo or a silent video.
//   FocusProofCamera <photoPath>                                   take a photo (JPEG), as before
//   FocusProofCamera <photoPath> <videoPath>                       Photo / Video switch; writes exactly one of them
//   FocusProofCamera --write-test <videoPath>                      3 s of synthetic frames through MovieWriter, no camera
//   FocusProofCamera --layout-snapshot <pngPath> photo|video|recording   the window's content as a PNG, no camera
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <IOKit/audio/IOAudioTypes.h>

static const double MinimumVideoSeconds = 1;
static const double MaximumVideoSeconds = 15 * 60;
// The size is checked once a second, so stop a little below 1 GiB to stay under it.
static const unsigned long long MaximumVideoBytes = (1ULL << 30) - (16ULL << 20);

static NSData *PhotoJPEG(CIImage *image) {
    if (!image) return nil;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    NSData *photo = [[CIContext context] JPEGRepresentationOfImage:image colorSpace:colorSpace
        options:@{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.9}];
    CGColorSpaceRelease(colorSpace);
    return photo;
}

static NSArray<AVCaptureDevice *> *LocalCameras(void) {
    AVCaptureDeviceDiscoverySession *discovery = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal]
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
    NSMutableArray<AVCaptureDevice *> *local = [NSMutableArray array];
    for (AVCaptureDevice *device in discovery.devices) {
        if (device.isContinuityCamera || device.transportType == kIOAudioDeviceTransportTypeVirtual
            || !device.isConnected || device.isSuspended) continue;
        if ([device.deviceType isEqualToString:AVCaptureDeviceTypeBuiltInWideAngleCamera]) {
            [local insertObject:device atIndex:0];
        } else {
            [local addObject:device];
        }
    }
    return local;
}

// Writes pixel buffers to a QuickTime movie: H.264, no audio track, sized by the first buffer.
// Frames that arrive while the encoder is busy are dropped. Use one instance from one serial queue.
@interface MovieWriter : NSObject
@property (readonly) BOOL failed;
@property (readonly) BOOL reachedLimit;
@property (readonly) NSUInteger frames;
- (instancetype)initWithURL:(NSURL *)url maximumSeconds:(double)maximum;
- (BOOL)isReady;
- (void)appendPixelBuffer:(CVPixelBufferRef)pixels time:(CMTime)time;
- (double)seconds;
- (void)finishWithCompletion:(void (^)(BOOL saved))completion;
- (void)cancel;
@end

@implementation MovieWriter {
    NSURL *_url;
    double _maximum;
    AVAssetWriter *_writer;
    AVAssetWriterInput *_input;
    AVAssetWriterInputPixelBufferAdaptor *_adaptor;
    CMTime _start, _last, _previous;
    BOOL _done;
}

- (instancetype)initWithURL:(NSURL *)url maximumSeconds:(double)maximum {
    if ((self = [super init])) {
        _url = url;
        _maximum = maximum;
        _start = _last = _previous = kCMTimeInvalid;
    }
    return self;
}

- (BOOL)startWithWidth:(size_t)width height:(size_t)height {
    [NSFileManager.defaultManager removeItemAtURL:_url error:NULL];
    _writer = [AVAssetWriter assetWriterWithURL:_url fileType:AVFileTypeQuickTimeMovie error:NULL];
    if (!_writer) return NO;
    double bitRate = MIN(8e6, MAX(1e6, (double)width * (double)height * 5));
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(width),
        AVVideoHeightKey: @(height),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(bitRate)},
    };
    if (![_writer canApplyOutputSettings:settings forMediaType:AVMediaTypeVideo]) return NO;
    _input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    _input.expectsMediaDataInRealTime = YES;
    _adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:_input sourcePixelBufferAttributes:nil];
    if (![_writer canAddInput:_input]) return NO;
    [_writer addInput:_input];
    return [_writer startWriting];
}

- (void)fail {
    _failed = YES;
    [self cancel];
}

- (BOOL)isReady {
    return !_writer || _input.readyForMoreMediaData;
}

- (void)appendPixelBuffer:(CVPixelBufferRef)pixels time:(CMTime)time {
    if (_done || _failed || _reachedLimit || !pixels || !CMTIME_IS_NUMERIC(time)) return;
    if (!_writer) {
        if (![self startWithWidth:CVPixelBufferGetWidth(pixels) height:CVPixelBufferGetHeight(pixels)]) {
            [self fail];
            return;
        }
        [_writer startSessionAtSourceTime:time];
        _start = time;
    }
    if (_writer.status != AVAssetWriterStatusWriting) {
        [self fail];
        return;
    }
    if (CMTIME_IS_NUMERIC(_last) && CMTimeCompare(time, _last) <= 0) return;
    if (CMTimeGetSeconds(CMTimeSubtract(time, _start)) > _maximum) {
        _reachedLimit = YES;
        return;
    }
    if (!_input.readyForMoreMediaData) return;
    if (![_adaptor appendPixelBuffer:pixels withPresentationTime:time]) {
        [self fail];
        return;
    }
    _previous = _last;
    _last = time;
    _frames += 1;
}

- (double)seconds {
    if (!CMTIME_IS_NUMERIC(_last)) return 0;
    return CMTimeGetSeconds(CMTimeSubtract(_last, _start));
}

// Calls completion once, on any queue, with whether the movie was saved. An unsaved movie is deleted.
- (void)finishWithCompletion:(void (^)(BOOL saved))completion {
    if (_done || _failed || !CMTIME_IS_NUMERIC(_last) || _writer.status != AVAssetWriterStatusWriting) {
        [self cancel];
        completion(NO);
        return;
    }
    _done = YES;
    // The last frame lasts as long as the one before it.
    CMTime end = CMTIME_IS_NUMERIC(_previous) ? CMTimeAdd(_last, CMTimeSubtract(_last, _previous)) : _last;
    [_input markAsFinished];
    [_writer endSessionAtSourceTime:end];
    AVAssetWriter *writer = _writer;
    NSURL *url = _url;
    [writer finishWritingWithCompletionHandler:^{
        BOOL saved = writer.status == AVAssetWriterStatusCompleted;
        if (!saved) [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
        completion(saved);
    }];
}

- (void)cancel {
    if (_writer.status == AVAssetWriterStatusWriting) [_writer cancelWriting];
    _done = YES;
    [NSFileManager.defaultManager removeItemAtURL:_url error:NULL];
}
@end

@interface PhotoApp : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate>
@property (strong) NSURL *outputURL;
@property (strong) NSURL *videoURL;  // nil: photo only, without the switch
@property (strong) NSWindow *window;
@property (strong) NSSegmentedControl *modeSwitch;
@property (strong) NSTextField *status;
@property (strong) NSButton *shutter;
@property (strong) AVCaptureSession *session;
@property (strong) dispatch_queue_t cameraQueue;
// Access these fields on cameraQueue.
@property (strong) AVCaptureVideoDataOutput *videoOutput;
@property BOOL hasFrame;
@property BOOL takingPhoto;
@property NSUInteger shot;
@property (strong) MovieWriter *writer;
@property BOOL writerReported;
// Access these fields on the main thread.
@property BOOL ready;
@property BOOL recording;
@property BOOL finishing;
@property BOOL startedVideo;
@property BOOL savedVideo;
@property NSTimeInterval recordStarted;
@property NSTimeInterval noticeUntil;
@property (strong) NSTimer *clockTimer;
@property (strong) NSTimer *limitTimer;
@end

@implementation PhotoApp
- (void)showStatus:(NSString *)message canTakePhoto:(BOOL)enabled {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.status.stringValue = message;
        self.shutter.enabled = enabled;
        if (!self.recording && !self.finishing) self.modeSwitch.enabled = YES;
    });
}

- (BOOL)videoMode {
    return self.videoURL && self.modeSwitch.selectedSegment == 1;
}

- (NSString *)readyMessage {
    return self.videoMode ? @"Frame your proof, then record." : @"Frame your proof, then take the photo.";
}

- (void)startCamera:(NSArray<AVCaptureDevice *> *)cameras atIndex:(NSUInteger)index {
    if (index == cameras.count) {
        NSString *message = cameras.count == 0 ? @"No camera is available. Open your Mac’s lid or connect a webcam."
            : @"Couldn’t start the camera. Check its connection or close other camera apps.";
        [self showStatus:message canTakePhoto:NO];
        return;
    }

    AVCaptureDevice *device = cameras[index];
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:NULL];
    if (!input || ![self.session canAddInput:input]) {
        [self startCamera:cameras atIndex:index + 1];
        return;
    }

    AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
    output.alwaysDiscardsLateVideoFrames = YES;
    output.videoSettings = @{(NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)};
    [self.session beginConfiguration];
    [self.session addInput:input];
    if ([self.session canSetSessionPreset:AVCaptureSessionPreset1280x720]) {
        self.session.sessionPreset = AVCaptureSessionPreset1280x720;
    }
    BOOL canAddOutput = [self.session canAddOutput:output];
    if (canAddOutput) [self.session addOutput:output];
    [self.session commitConfiguration];

    if (canAddOutput) {
        self.videoOutput = output;
        [output setSampleBufferDelegate:self queue:self.cameraQueue];
        [self.session startRunning];
    }
    dispatch_block_t tryNext = ^{
        self.videoOutput = nil;
        [self.session stopRunning];
        [output setSampleBufferDelegate:nil queue:NULL];
        [self.session beginConfiguration];
        if (canAddOutput) [self.session removeOutput:output];
        [self.session removeInput:input];
        self.session.sessionPreset = AVCaptureSessionPresetHigh;
        [self.session commitConfiguration];
        [self startCamera:cameras atIndex:index + 1];
    };
    if (!self.session.isRunning) {
        tryNext();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), self.cameraQueue, ^{
        if (!self.hasFrame) tryNext();
    });
}

- (void)openCamera {
    AVAuthorizationStatus authorization = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    void (^openIfAllowed)(BOOL) = ^(BOOL granted) {
        if (!granted) {
            [self showStatus:@"Allow Focus Proof Camera in System Settings → Privacy & Security → Camera."
                canTakePhoto:NO];
            return;
        }
        dispatch_async(self.cameraQueue, ^{
            [self startCamera:LocalCameras() atIndex:0];
        });
    };
    if (authorization == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:openIfAllowed];
    } else {
        openIfAllowed(authorization == AVAuthorizationStatusAuthorized);
    }
}

- (void)cameraIsReady {
    self.ready = YES;
    if (self.recording || self.finishing) return;
    self.status.stringValue = [self readyMessage];
    self.shutter.enabled = YES;
}

- (void)modeChanged:(id)sender {
    (void)sender;
    self.shutter.title = self.videoMode ? @"Record" : @"Take Photo";
    if (self.ready) self.status.stringValue = [self readyMessage];
}

- (void)shutterPressed:(id)sender {
    if (!self.videoMode) {
        [self takePhoto:sender];
    } else if (self.recording) {
        [self stopPressed];
    } else if (!self.finishing) {
        [self startRecording];
    }
}

- (void)takePhoto:(id)sender {
    (void)sender;
    self.shutter.enabled = NO;
    self.modeSwitch.enabled = NO;
    self.status.stringValue = @"Taking photo…";
    dispatch_async(self.cameraQueue, ^{
        self.takingPhoto = YES;
        NSUInteger shot = ++self.shot;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), self.cameraQueue, ^{
            if (self.takingPhoto && self.shot == shot) {
                self.takingPhoto = NO;
                [self showStatus:@"The camera didn’t deliver an image. Try again." canTakePhoto:YES];
            }
        });
    });
}

// The controls while a video records; also used by --layout-snapshot.
- (void)showRecordingControls {
    self.modeSwitch.enabled = NO;
    self.shutter.title = @"Stop";
    self.shutter.enabled = YES;
    [self showRecordingTime];
}

- (void)showRecordingTime {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now < self.noticeUntil) return;
    long elapsed = (long)MAX(0, floor(now - self.recordStarted));
    self.status.stringValue = [NSString stringWithFormat:@"Recording %ld:%02ld", elapsed / 60, elapsed % 60];
}

- (NSTimer *)repeatEvery:(NSTimeInterval)interval do:(SEL)selector {
    __weak PhotoApp *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *t) {
        (void)t;
        PhotoApp *strongSelf = weakSelf;
        if (strongSelf) ((void (*)(id, SEL))[strongSelf methodForSelector:selector])(strongSelf, selector);
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    return timer;
}

- (void)stopTimers {
    [self.clockTimer invalidate];
    [self.limitTimer invalidate];
    self.clockTimer = nil;
    self.limitTimer = nil;
}

- (void)startRecording {
    self.recording = YES;
    self.startedVideo = YES;
    self.recordStarted = NSProcessInfo.processInfo.systemUptime;
    self.noticeUntil = 0;
    [self showRecordingControls];
    MovieWriter *writer = [[MovieWriter alloc] initWithURL:self.videoURL maximumSeconds:MaximumVideoSeconds];
    dispatch_async(self.cameraQueue, ^{
        self.writerReported = NO;
        self.writer = writer;
    });
    self.clockTimer = [self repeatEvery:0.5 do:@selector(showRecordingTime)];
    self.limitTimer = [self repeatEvery:1 do:@selector(checkLimits)];
}

- (void)checkLimits {
    if (!self.recording) return;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:self.videoURL.path error:NULL];
    BOOL tooBig = [attributes[NSFileSize] unsignedLongLongValue] >= MaximumVideoBytes;
    BOOL tooLong = NSProcessInfo.processInfo.systemUptime - self.recordStarted >= MaximumVideoSeconds;
    if (tooBig || tooLong) [self finishRecording];
}

- (void)stopPressed {
    __block double seconds = 0;
    dispatch_sync(self.cameraQueue, ^{
        seconds = self.writer.seconds;
    });
    if (seconds < MinimumVideoSeconds) {
        self.status.stringValue = @"Record at least a second.";
        self.noticeUntil = NSProcessInfo.processInfo.systemUptime + 1.5;
        return;
    }
    [self finishRecording];
}

// Stop recording and keep the movie: Stop, or a limit was reached.
- (void)finishRecording {
    if (!self.recording) return;
    self.recording = NO;
    self.finishing = YES;
    [self stopTimers];
    self.shutter.enabled = NO;
    self.status.stringValue = @"Saving the video…";
    dispatch_async(self.cameraQueue, ^{
        MovieWriter *writer = self.writer;
        self.writer = nil;
        void (^done)(BOOL) = ^(BOOL saved) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self recordingFinished:saved];
            });
        };
        if (writer) {
            [writer finishWithCompletion:done];
        } else {
            done(NO);
        }
    });
}

- (void)recordingFinished:(BOOL)saved {
    if (!self.finishing) return;
    self.finishing = NO;
    if (saved) {
        self.savedVideo = YES;
        [NSApp terminate:nil];
        return;
    }
    [NSFileManager.defaultManager removeItemAtURL:self.videoURL error:NULL];
    [self showVideoIdle:@"Couldn’t save the video. Try again."];
}

- (void)recordingFailed {
    if (!self.recording) return;
    self.recording = NO;
    [self stopTimers];
    dispatch_async(self.cameraQueue, ^{
        [self.writer cancel];
        self.writer = nil;
    });
    [self showVideoIdle:@"Couldn’t record the video. Try again."];
}

- (void)showVideoIdle:(NSString *)message {
    self.shutter.title = @"Record";
    self.shutter.enabled = YES;
    self.modeSwitch.enabled = YES;
    self.status.stringValue = message;
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
    fromConnection:(AVCaptureConnection *)connection {
    (void)connection;
    if (output != self.videoOutput) return;
    CVPixelBufferRef pixels = CMSampleBufferGetImageBuffer(sample);
    if (!pixels) return;
    if (!self.hasFrame) {
        self.hasFrame = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self cameraIsReady];
        });
    }
    MovieWriter *writer = self.writer;
    if (writer) {
        [writer appendPixelBuffer:pixels time:CMSampleBufferGetPresentationTimeStamp(sample)];
        if ((writer.failed || writer.reachedLimit) && !self.writerReported) {
            self.writerReported = YES;
            BOOL failed = writer.failed;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (failed) {
                    [self recordingFailed];
                } else {
                    [self finishRecording];
                }
            });
        }
    }
    if (!self.takingPhoto) return;
    self.takingPhoto = NO;
    NSData *photo = PhotoJPEG([CIImage imageWithCVPixelBuffer:pixels]);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (photo && [photo writeToURL:self.outputURL options:0 error:NULL]) {
            [NSApp terminate:nil];
        } else {
            [self showStatus:@"Couldn’t save the photo. Try again." canTakePhoto:YES];
        }
    });
}

// The window and its controls. Without a session (--layout-snapshot) the preview stays black.
- (void)buildWindowWithSession:(AVCaptureSession *)session {
    BOOL withSwitch = self.videoURL != nil;
    NSRect frame = NSMakeRect(0, 0, 544, 412);
    self.window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.title = withSwitch ? @"Camera" : @"Take photo";
    NSView *content = self.window.contentView;

    NSView *preview = [[NSView alloc] initWithFrame:NSMakeRect(16, 76, 512, 320)];
    preview.wantsLayer = YES;
    preview.layer.backgroundColor = NSColor.blackColor.CGColor;
    if (session) {
        AVCaptureVideoPreviewLayer *previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:session];
        previewLayer.frame = preview.bounds;
        previewLayer.videoGravity = AVLayerVideoGravityResizeAspect;
        [preview.layer addSublayer:previewLayer];
    }
    [content addSubview:preview];

    CGFloat statusX = 16;
    if (withSwitch) {
        self.modeSwitch = [NSSegmentedControl segmentedControlWithLabels:@[@"Photo", @"Video"]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(modeChanged:)];
        self.modeSwitch.selectedSegment = 0;
        [self.modeSwitch sizeToFit];
        NSSize size = self.modeSwitch.frame.size;
        self.modeSwitch.frame = NSMakeRect(16, round(35 - size.height / 2), size.width, size.height);
        [content addSubview:self.modeSwitch];
        statusX = NSMaxX(self.modeSwitch.frame) + 12;
    }

    self.status = [NSTextField wrappingLabelWithString:@"Opening the Mac camera…"];
    if (withSwitch) {
        // Beside the switch the status is centred on the row, however many lines it takes.
        NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(statusX, 11, 323 - statusX, 48)];
        [content addSubview:row];
        self.status.translatesAutoresizingMaskIntoConstraints = NO;
        self.status.preferredMaxLayoutWidth = row.frame.size.width;
        [row addSubview:self.status];
        [NSLayoutConstraint activateConstraints:@[
            [self.status.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [self.status.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [self.status.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [self.status.heightAnchor constraintLessThanOrEqualToAnchor:row.heightAnchor],
        ]];
    } else {
        self.status.frame = NSMakeRect(statusX, 11, 323 - statusX, 48);
        [content addSubview:self.status];
    }

    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:NSApp action:@selector(terminate:)];
    cancel.frame = NSMakeRect(330, 20, 83, 30);
    cancel.keyEquivalent = @"\e";
    [content addSubview:cancel];
    self.shutter = [NSButton buttonWithTitle:@"Take Photo" target:self action:@selector(shutterPressed:)];
    self.shutter.frame = NSMakeRect(421, 20, 107, 30);
    self.shutter.keyEquivalent = @"\r";
    self.shutter.enabled = NO;
    [content addSubview:self.shutter];
}

// Puts the controls in a state for --layout-snapshot, through the same methods the real window uses.
- (void)showSnapshotState:(NSString *)state {
    self.modeSwitch.selectedSegment = [state isEqualToString:@"photo"] ? 0 : 1;
    [self modeChanged:nil];
    [self cameraIsReady];
    if ([state isEqualToString:@"recording"]) {
        self.recordStarted = NSProcessInfo.processInfo.systemUptime - 12.2;
        [self showRecordingControls];
    }
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSMenu *menu = [NSMenu new];
    NSMenuItem *appItem = [menu addItemWithTitle:@"Focus Proof Camera" action:nil keyEquivalent:@""];
    appItem.submenu = [[NSMenu alloc] initWithTitle:@"Focus Proof Camera"];
    [appItem.submenu addItemWithTitle:@"Quit Focus Proof Camera" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.session = [AVCaptureSession new];
    self.cameraQueue = dispatch_queue_create("com.focus.proof-camera.capture", DISPATCH_QUEUE_SERIAL);
    [self buildWindowWithSession:self.session];
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activate];
    [self openCamera];
}

// Cancel, Escape, Quit or closing the window while a video records or saves: keep no movie.
- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    if (!self.startedVideo || self.savedVideo) return;
    [self stopTimers];
    dispatch_sync(self.cameraQueue, ^{
        [self.writer cancel];
        self.writer = nil;
    });
    [NSFileManager.defaultManager removeItemAtURL:self.videoURL error:NULL];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}
@end

static NSURL *FileURL(const char *path) {
    return [NSURL fileURLWithFileSystemRepresentation:path isDirectory:NO relativeToURL:nil];
}

// Writes 3 s of moving synthetic 640×360 frames at 15 fps through MovieWriter, as a recording would.
static int WriteTest(NSURL *url) {
    const size_t width = 640, height = 360;
    const int fps = 15, count = 3 * fps;
    MovieWriter *writer = [[MovieWriter alloc] initWithURL:url maximumSeconds:MaximumVideoSeconds];
    for (int index = 0; index < count; index++) {
        CVPixelBufferRef pixels = NULL;
        NSDictionary *attributes = @{(NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{}};
        if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            (__bridge CFDictionaryRef)attributes, &pixels) != kCVReturnSuccess) return EXIT_FAILURE;
        CVPixelBufferLockBaseAddress(pixels, 0);
        uint8_t *base = CVPixelBufferGetBaseAddress(pixels);
        size_t stride = CVPixelBufferGetBytesPerRow(pixels);
        size_t bar = (size_t)index * (width - 40) / (size_t)count;
        for (size_t y = 0; y < height; y++) {
            uint8_t *row = base + y * stride;
            for (size_t x = 0; x < width; x++) {
                BOOL inBar = x >= bar && x < bar + 40;
                row[x * 4 + 0] = inBar ? 255 : (uint8_t)(x * 255 / width);
                row[x * 4 + 1] = inBar ? 255 : (uint8_t)(y * 255 / height);
                row[x * 4 + 2] = inBar ? 255 : (uint8_t)(index * 255 / count);
                row[x * 4 + 3] = 255;
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, 0);
        for (int wait = 0; !writer.isReady && wait < 2000; wait++) usleep(1000);
        [writer appendPixelBuffer:pixels time:CMTimeMake(index, fps)];
        CVPixelBufferRelease(pixels);
        if (writer.failed) return EXIT_FAILURE;
    }
    if (writer.frames != (NSUInteger)count) {
        [writer cancel];
        return EXIT_FAILURE;
    }
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    __block BOOL saved = NO;
    [writer finishWithCompletion:^(BOOL ok) {
        saved = ok;
        dispatch_semaphore_signal(finished);
    }];
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)) != 0) return EXIT_FAILURE;
    return saved ? EXIT_SUCCESS : EXIT_FAILURE;
}

// Builds the switch window's content off screen in a state and saves it as a PNG. Never touches the camera.
static int LayoutSnapshot(NSURL *url, NSString *state) {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyProhibited];
    PhotoApp *camera = [PhotoApp new];
    camera.videoURL = FileURL("/dev/null");
    __block NSData *png = nil;
    [app.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [camera buildWindowWithSession:nil];
        [camera showSnapshotState:state];
        NSView *content = camera.window.contentView;
        [content layoutSubtreeIfNeeded];
        NSRect bounds = content.bounds;
        NSBitmapImageRep *image = [content bitmapImageRepForCachingDisplayInRect:bounds];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:image];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(bounds);
        [NSGraphicsContext restoreGraphicsState];
        [content cacheDisplayInRect:bounds toBitmapImageRep:image];
        png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    }];
    return png && [png writeToURL:url atomically:YES] ? EXIT_SUCCESS : EXIT_FAILURE;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc >= 2 && strncmp(argv[1], "--", 2) == 0) {
            if (argc == 3 && strcmp(argv[1], "--write-test") == 0) return WriteTest(FileURL(argv[2]));
            if (argc == 4 && strcmp(argv[1], "--layout-snapshot") == 0) {
                NSString *state = @(argv[3]);
                if (![@[@"photo", @"video", @"recording"] containsObject:state]) return EXIT_FAILURE;
                return LayoutSnapshot(FileURL(argv[2]), state);
            }
            return EXIT_FAILURE;
        }
        if (argc != 2 && argc != 3) return EXIT_FAILURE;
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) PhotoApp *delegate = [PhotoApp new];
        delegate.outputURL = FileURL(argv[1]);
        if (argc == 3) delegate.videoURL = FileURL(argv[2]);
        app.delegate = delegate;
        [app run];
    }
    return EXIT_SUCCESS;
}
