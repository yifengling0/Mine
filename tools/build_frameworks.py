# SPDX-License-Identifier: MIT
"""Build original Mine framework sources as normal Darwin framework images."""
from pathlib import Path
import plistlib
import json
import re
import shutil
from build_graphemes import generate as generate_grapheme_table
from build_suffixes import generate as generate_suffix_table
from build_security import build_security_objects
from guest_versions import with_macos_deployment
from prepare_sound_classifier import build_resources as build_soundanalysis_resources

PRIVATE_FRAMEWORKS = {'ViewBridge', 'PlugInKit', 'CoreAnalytics', 'PackageKit'}

FRAMEWORKS = {
    'Foundation': (['NSWordCompat.m', 'NSAutoreleasePool.m', 'NSThread.m', 'NSLock.m', 'NSGeometry.m', 'NSString.m',
                    'FoundationExtras.m', 'LegacyMapTable.m', 'NSCache.m', 'NSCondition.m', 'NSConditionLock.m', 'NSIndexPath.m', 'NSUndoManager.m', 'NSFileCoordinator.m', 'NSLayoutConstraint.m', 'NSVisualFormat.mm',
                    'NSException.m', 'NSValue.m', 'NSMethodSignature.m', 'NSInvocation.m', 'Invocation-x86_64.S', 'NSObjectMessages.m',
                    'Forward-x86_64.S', 'NSCollections.m', 'NSNumber.m', 'NSDate.m', 'NSRunLoop.m', 'NSPort.m', 'NSUserNotification.m', 'NSUserActivity.m',
                    'NSOperation.m', 'NSNetServices.m', 'NSNotification.m', 'NSNotificationQueue.m', 'NSData.m', 'SwiftDataSupport.m', 'NSError.m', 'NSSet.m', 'NSOrderedSet.m',
                    'NSIndexSet.mm', 'NSEnumeration.mm', 'NSKeyValueCoding.mm', 'NSKeyValueObserving.m',
                    'NSProxy.m', 'NSUUID.m', 'NSLocale.m', 'NSHost.m', 'NSStringText.mm', 'NSRegularExpression.mm', 'NSTextCheckingResult.mm', 'NSStringFormat.mm',
                    'NSValueTransformer.m', 'NSConstantNumbers.m', 'NSJSONSerialization.mm', 'NSPropertyList.mm', 'NSKeyedArchiver.mm',
                    'NSCharacterSet.mm', 'NSPathUtilities.mm', 'NSURL.mm', 'NSFileManager.mm', 'NSHFSFileTypes.mm', 'NSFileSecurity.m', 'NSFileHandle.m', 'NSFileVersion.m', 'NSFileWrapper.m',
                    'NSFileContents.m', 'NSBundle.m', 'NSBundleLocalization.m', 'NSUserDefaults.m', 'NSUbiquitousKeyValueStore.m', 'NSKeyedUnarchiver.mm', 'NSUnarchiver.mm',
                    'NSSortDescriptor.m', 'NSAttributedString.m', 'NSPredicate.mm', 'NSDateFormatter.mm', 'NSLinguisticTagger.m', 'NSMetadata.m',
                    'NSTimeZone.mm', 'NSCalendar.mm', 'NSCalendarDate.mm', 'NSDateComponents.m', 'NSDecimalNumber.mm', 'NSNumberFormatter.mm','NSMeasurement.mm', 'MineNumberFormatStyle.mm', 'NSProcessInfo.m', 'NSProgress.m', 'NSItemProvider.m', 'NSTask.mm',
                    'NSAffineTransform.m', 'NSURLRequest.m', 'NSHTTPCookie.mm', 'NSURLSession.mm', 'NSURLDownload.m', 'NSXMLDocument.m', 'NSXMLParser.m',
                    'NSAppleEventDescriptor.m', 'NSAppleEventManager.m', 'NSAppleScript.m', 'NSScriptCommand.m', 'NSScriptClassDescription.m', 'NSScriptObjectSpecifier.m', 'NSScanner.m', 'NSDistributedNotificationCenter.m', 'NSStream.m', 'NSConnection.m', 'NSXPCInterface.m', 'NSXPCConnection.m', 'NSXPCService.m', 'LaunchJobs.m', 'NSXPCSlots.m', 'NSExtension.m', 'NSExtensionContext.m', 'NSExtensionItem.m', 'XPCBlockCapture.S', 'xpc_transport.c'], []),
    'NaturalLanguage': (['NLTokenizer.mm'], ['Foundation']),
    'CoreFoundation': (['CFWordCompat.m', 'CFEpoch.c','CFFileSecurity.m','CFDateMetadata.m','CFMetadataKeys.m','CFNumberMetadata.m','CFTypeIdentity.m','CFError.m','CFRuntime.m','CFNotificationCenter.m','CFRunLoop.m', 'CFByteStream.m', 'CFValues.m', 'CFAllocator.m', 'CFCollections.m', 'CFDataValues.m', 'CFNumber.m', 'CFTextValues.m', 'CFAttributedString.m', 'CFDictionary.m', 'CFSet.m', 'CFBag.m', 'CFCharacterSet.m', 'CFSocket.m', 'CFFileDescriptor.m', 'CFUserNotification.m', 'CFMachPort.m', 'CFMessagePort.m'], ['Foundation']),
    'CoreAnalytics': (['CoreAnalytics.m'], ['Foundation']),
    'ServiceManagement': (['LoginItems.m','Jobs.m'], ['AppKit','CoreServices','CoreFoundation','Foundation']),
    'CoreData': (['CoreData.m', 'ManagedObjectPublishing.m', 'CoreDataAccessors.m', 'CoreDataModel.m', 'CoreDataSQLite.m', 'CoreDataRelationships.m', 'CoreDataValues.m', 'CoreDataMigration.m', 'CoreDataContainer.m'], ['Foundation']),
    'CFNetwork': (['CFWordCompat.m', 'CFProxySupport.mm', 'CFProxyAutoConfiguration.mm', 'CFProxyKeys.m', 'CFHost.m'],
                  ['Foundation', 'CoreFoundation', 'JavaScriptCore']),
    'CoreServices': (['WordCompat.m', 'UTType.m','Files.m','Folders.m','Resources.m','IconRef.m','Components.m','Timing.m','AEDataModel.m','AEHelpers.m','Backup.m','UnicodeUtilities.c','LaunchServices.m','LSSharedFileList.m','CSIdentity.m','FSEvents.m','MetadataCatalog.m','MetadataContent.m','MetadataItem.m','MetadataQuery.m','Float80.c','FixMath.c','DateTimeUtils.c'], ['Foundation','DiskArbitration','IOKit']),
    'ColorSync': (['ColorSync.m'], ['Foundation', 'CoreFoundation', 'CoreServices']),
    'CoreGraphics': (['CGWordCompat.m', 'Geometry.m', 'WindowList.m', 'DisplayStream.m', 'Resources.m', 'ColorSpace.m', 'ImageDecode.c', 'CGFontData.m', 'CGImage.m', 'Context.mm', 'PDF.m'], ['Foundation','CoreFoundation','ColorSync','IOSurface']),
    'CoreVideo': (['CVWordCompat.m', 'DisplayLink.c', 'PixelBuffer.m', 'PixelFormatDescription.m', 'ImageColor.m', 'MetalTextureCache.m', 'OpenGLTextureCache.m'], ['CoreFoundation','Foundation','CoreGraphics','IOSurface']),
    'CoreMedia': (['CMWordCompat.m', 'BaseObject.m', 'SampleDescriptions.m', 'MediaPlugins.m', 'Tags.m', 'VideoTags.m', 'TaggedBuffers.m', 'Media.m','BlockBuffer.m','MemoryPool.m','SimpleQueue.m','Time.m','Clock.m','VideoParameterSets.m'], ['CoreFoundation','Foundation','CoreVideo']),
    'MediaToolbox': (['AudioProcessingTap.m', 'ByteSource.m', 'ReaderServices.m', 'FormatReaders.m'], ['Foundation','CoreFoundation','CoreMedia']),
    'VideoToolbox': (['CodecRegistry.m', 'PluginDecoder.m', 'PluginEncoder.m', 'Decompression.m','PixelTransfer.m','PropertyKeys.m','Compression.m','FrameSilo.m','RAW.m'], ['CoreMedia','CoreVideo','CoreFoundation','Foundation']),
    'VideoDecodeAcceleration': (['Decoder.m'], ['VideoToolbox', 'CoreMedia', 'CoreFoundation', 'Foundation']),
    'IOSurface': (['Surface.m'], ['CoreFoundation','Foundation']),
    'Metal': (['Metal.m','TexturePass.m','MetalHost.c','MTLCaptureManager.m','MTLDepthStencilDescriptor.m','MTLSamplerDescriptor.m','MTLStencilDescriptor.m','MTLVertexDescriptor.m','MTLDescriptors.m'], ['Foundation','IOSurface','CoreVideo']),
    'MetalFX': (['MetalFX.m'], ['Metal','Foundation']),
    'DeviceCheck': (['DeviceCheck.m'], ['Foundation', 'Security']),
    'Speech': (['Speech.m'], ['Foundation']),
    'OSLog': (['OSLog.m'], ['Foundation']),
    'ScreenCaptureKit': (['ScreenCaptureKit.m'], ['Foundation','CoreFoundation','CoreGraphics','CoreMedia','CoreVideo']),
    'BackgroundAssets': (['Download.m', 'Manager.m', 'Transfer.mm'], ['Foundation']),
    'EventKit': (['EventKit.m'], ['Foundation']),
    'Contacts': (['Contacts.m'], ['Foundation']),
    'MapKit': (['MapKit.m'], ['Foundation','AppKit','CoreLocation','CoreGraphics']),
    'VisionKit': (['VisionKit.m'], ['Foundation','AppKit','CoreGraphics','CoreImage']),
    'Hypervisor': (['Hypervisor.c'], []),
    'SpriteKit': (['SKWordCompat.m', 'SpriteKit.m'], ['Foundation','AppKit','CoreGraphics']),
    'GameplayKit': (['GameplayKit.m'], ['Foundation']),
    'ModelIO': (['ModelIO.m'], ['Foundation']),
    'MetricKit': (['MetricKit.m'], ['Foundation']),
    'FileProvider': (['FileProvider.m'], ['Foundation']),
    'CoreHaptics': (['CoreHaptics.m'], ['Foundation']),
    'MetalPerformanceShaders': (['MPSWordCompat.m', 'ImageScale.m','TensorKernels.m','Convolution.m','NDArray.m'], ['Metal','Foundation','IOSurface','CoreFoundation']),
    'MetalPerformanceShadersGraph': (['MPSGraph.m'], ['MetalPerformanceShaders','Metal','Foundation','IOSurface','CoreFoundation']),
    'ImageIO': (['ImageIOWordCompat.m', 'ImageIO.m', 'Metadata.m'], ['CoreGraphics','CoreFoundation','Foundation']),
    'CoreImage': (['CoreImageWordCompat.m', 'CoreImage.m','CIDetector.m'], ['CoreGraphics','CoreFoundation','CoreVideo','ImageIO','Foundation','IOSurface','Metal']),
    'Accelerate': (['WordCompat.c', 'Vector.c', 'FFT.c', 'Matrix.c', 'Lapack.c', 'Image.m', 'YCbCr.c', 'Resample.c', 'BNNSGraph.mm'], ['Foundation', 'CoreFoundation', 'CoreGraphics', 'CoreML', 'CoreVideo']),
    'CoreText': (['CTWordCompat.m', 'CTFont.m', 'CTFontFeatures.m', 'CTParagraphStyle.m', 'CTLayout.mm', 'CTFrame.mm'], ['Foundation','CoreFoundation','CoreGraphics']),
    'AudioUnit': (['AudioUnit.c'], ['CoreAudio', 'CoreFoundation']),
    'AudioToolbox': (['AudioWordCompat.c', 'AudioFormat.c','AudioConverter.c','AudioHardwareService.c','AUGraph.c','AUListener.c','AudioFile.c','MusicSequence.c','AudioQueue.c'], ['AudioUnit', 'CoreAudio', 'CoreFoundation']),
    'ApplicationServices': (['WordCompat.m', 'Processes.c','Accessibility.m','Drag.m','Pasteboard.m','PlotIcon.m'], ['Foundation','AppKit','CoreFoundation','CoreServices','ImageIO']),
    'Security': (['TransformKeys.m', 'CSSMCertificate.c', 'CSSMOIDs.c', 'SecCertificate.m', 'SecKey.m',
                  'SecPolicy.m', 'SecTrust.m', 'SecItemKeys.m', 'SecCode.m', 'SecRequirement.m', 'SecUnavailable.c', 'SecItemPacket.m', 'SecItem.m', 'SecRandom.c', 'SecureTransport.m', 'SecIdentity.m', 'SecKeychain.m'], ['Foundation', 'CoreFoundation']),
    'ScriptingBridge': (['SBApplication.m'], ['Foundation']),
    'GSS': (['GSSWordCompat.c', 'GSS.c'], []),
    'OpenDirectory': (['OpenDirectory.m'], ['Foundation']),
    'SystemConfiguration': (['SCWordCompat.m', 'ComputerName.m', 'SCDynamicStore.m','ProxyKeys.m','Network.m'], ['Foundation', 'CoreFoundation','CFNetwork']),
    'CoreAudio': (['AudioObject.c', 'AudioListener.c', 'AudioDevice.c'], ['CoreFoundation']),
    'OpenGL': (['GLWordCompat.c', 'OpenGL.c'], ['CoreVideo','CoreFoundation']),
    'AGL': (['AGL.c'], ['OpenGL']),
    'IOKit': (['IOWordCompat.m', 'IOMatching.m','IOPower.m','IODisplay.m'], ['Foundation','CoreFoundation','SystemConfiguration']),
    'LocalAuthentication': (['LAContext.m'], ['Foundation']),
    'CoreBluetooth': (['Bluetooth.m'], ['Foundation']),
    'IOBluetooth': (['Bluetooth.m'], ['Foundation','CoreBluetooth']),
    'CoreMIDI': (['MIDIServices.m'], ['Foundation','CoreFoundation']),
    'MediaAccessibility': (['Captions.m'], ['Foundation','CoreFoundation','CoreText','CoreGraphics']),
    'MediaPlayer': (['NowPlaying.m','RemoteCommands.m'], ['Foundation']),
    'AuthenticationServices': (['Authorization.m', 'WebAuthenticationSession.m'], ['Foundation', 'AppKit']),
    'SafariServices': (['SFUniversalLink.m'], ['Foundation']),
    'SecurityInterface': (['SFWordCompat.m', 'CertificatePanel.m'], ['AppKit','Security','CoreFoundation','Foundation']),
    'ForceFeedback': (['Effects.c'], ['IOKit','CoreFoundation']),
    'CryptoTokenKit': (['TKTokenWatcher.m'], ['Foundation']),
    'DiskArbitration': (['DiskArbitration.m'], ['CoreFoundation','Foundation']),
    'AVFAudio': (['AVAudioFormat.m', 'AVAudioBuffer.m', 'AVAudioFile.m', 'AVSpeechSynthesis.m'], ['Foundation', 'AudioToolbox', 'AppKit']),
    'CoreMediaIO': (['Devices.m', 'Graph.m', 'Samples.m'], ['Foundation', 'AVFoundation', 'CoreFoundation', 'CoreMedia', 'CoreVideo', 'CoreServices', 'AudioUnit']),
    'Cinematic': (['AssetInfo.m','Detection.m','ObjectTracker.m','RenderingAttributes.m','Script.m','ScriptChanges.m'], ['Foundation','AVFoundation','CoreFoundation','CoreMedia','CoreGraphics','CoreVideo']),
    'MultipeerConnectivity': (['PeerSession.m', 'PeerDiscovery.m'], ['Foundation']),
    'SoundAnalysis': (['SoundAnalysis.m'], ['Foundation', 'AVFAudio', 'CoreMedia']),
    'MLCompute': (['MLCompute.m'], ['Foundation', 'Metal']),
    'CoreML': (['MultiArray.m', 'FeatureValues.m', 'Model.mm', 'MLNeural.mm', 'MLMIL.mm'], ['Foundation', 'CoreFoundation', 'CoreVideo']),
    'Vision': (['Vision.m'], ['Foundation', 'CoreFoundation', 'CoreGraphics', 'CoreVideo', 'CoreML', 'CoreImage']),
    'iTunesLibrary': (['ITLibrary.m'], ['Foundation']),
    'UniformTypeIdentifiers': (['UTType.m'], ['CoreServices','Foundation']),
    'QuartzCore': (['CAWordCompat.m', 'CALayer.m','CAFilter.m','CAReplicatorLayer.m','CAEmitterLayer.mm','CATransformLayer.mm','CAOpenGLLayer.m','CAMetalLayer.m','CAEDRMetadata.m','CARenderer.m','CAMediaTimingFunction.m','CAAnimation.m','CATransform3D.c','CALayerTypes.mm'], ['Foundation','Metal','IOSurface','CoreFoundation','CoreGraphics','CoreText','OpenGL']),
    'AVFoundation': (['AVWordCompat.m', 'AVPlayerLayer.m', 'AssetTypes.m','Caption.m','CaptionConversion.m','CaptionRenderer.m','Composition.m','CompositionReader.m','VideoComposition.m','VideoCompositionReader.m','VideoSurfaceReader.m','Player.m','PlayerAudio.m','PlayerVideo.m','SampleBufferDisplayLayer.m','SampleBufferGenerator.m','AVCaptureDevice.m','AVCaptureInput.m','AVCaptureScreenInput.m','AVCaptureOutput.m','AVCaptureDataOutputSynchronizer.m','StillImageOutput.m','PhotoOutput.m','AVCaptureSession.m','AVAsset.m','AVConstants.m','MetadataItem.m','MetadataGroup.m','Movie.m','MovieMetadata.m','AssetReader.m','AudioReader.m','AudioMix.m','AVAssetExportSession.m','AVAssetImageGenerator.m','AVAssetWriter.m'], ['CoreImage','ImageIO','Foundation','AVFAudio','CoreMedia','CoreVideo','CoreFoundation','CoreGraphics','CoreText','Metal','IOSurface','QuartzCore','VideoToolbox','MediaToolbox','AudioToolbox','AudioUnit']),
    'QuickLook': (['Thumbnail.m'], ['Foundation', 'CoreFoundation', 'CoreGraphics']),
    'QuickLookThumbnailing': (['ThumbnailGenerator.m'], ['Foundation', 'CoreFoundation', 'CoreGraphics', 'QuickLook']),
    'CoreTelephony': (['Identity.c'], []),
    'GLKit': (['GLKMatrix4.c'], []),
    'QuickLookUI': (['Preview.m'], ['Foundation', 'AppKit', 'CoreFoundation', 'CoreGraphics', 'QuickLook']),
    'Quartz': ([], []),
    'AppKit': (['NSWordCompat.m', 'NSConstants.m', 'NSAppearance.m', 'NSAnimationContext.m', 'NSAnimation.m', 'NSCursor.m', 'NSDocumentController.m', 'NSLevelIndicator.m', 'NSPathControl.m', 'NSBrowser.m', 'NSHapticFeedbackManager.m', 'NSResponder.m', 'NSEvent.m', 'NSApplication.m', 'NSWindow.m', 'NSView.m',
                'NSGraphics.m', 'NSGradient.mm', 'NSImage.mm', 'AssetCatalog.mm', 'NSImageView.m','NSOpenGL.m','NSBindings.m', 'NSMenu.m', 'MineMenuSession.m', 'NSControl.m', 'NSFont.m', 'NSFontDescriptor.m', 'NSGlyphInfo.m', 'NSAttributedStringHTML.m', 'NSAttributedStringRTF.m', 'NSTextAttachment.m', 'NSFontManager.m', 'NSLayoutManager.mm', 'NSTextRange.m', 'NSTextContentManager.m', 'NSTextLayoutManager.m', 'NSTextLayoutFragment.m', 'NSParagraphStyle.m', 'NSTextTable.m', 'NSFilePanel.m', 'NSPasteboard.m', 'NSRunningApplication.m', 'NSScreen.m', 'NSSecureTextField.m', 'NSShadow.mm', 'NSSound.m', 'NSStatusBar.m', 'NSStepper.m', 'NSOutlineView.mm',
                'NSToolbar.m', 'NSWorkspace.m', 'NSUserDefaultsController.m', 'NSArrayController.m', 'NSTableColumnBinding.m', 'NSAccessibility.m', 'NSAccessibilityNames.m', 'NSAccessibilityElement.m', 'NSColorPanel.m', 'NSColorList.m', 'NSColorSampler.m', 'NSDragging.m', 'NSGestureRecognizer.m', 'NSTextInputContext.m', 'NSTrackingArea.m', 'NSLayoutConstraint.mm', 'NSNib.m', 'NSControllers.m','NSTitlebarAccessoryViewController.m', 'NSSlider.m',
                'NSSegmentedControl.m', 'NSStackView.m', 'NSGridView.mm', 'NSDecorativeControls.m', 'NSTextView.m', 'NSTextField.m', 'NSTokenField.m', 'NSTreeNode.m', 'NSDatePicker.m',
                'NSPopUpButton.m', 'NSComboBox.m', 'NSSearchField.m', 'NSRuleEditor.m', 'NSBezierPath.mm', 'NSScrollView.m', 'NSRulerView.m', 'NSTableView.m', 'NSCollectionView.mm',
                'NSTabView.m', 'NSTabViewController.m', 'NSPageController.m', 'NSSplitView.m', 'NSMatrix.m', 'NSModal.m', 'NSAlert.m', 'NSPopover.m', 'NSTouchBar.m', 'NSFilePromise.m', 'NSHelpManager.m', 'NSPrintOperation.m', 'NSPrintPanel.m', 'NSSpellChecker.m', 'NSSpeechSynthesizer.m', 'NSTypesetter.m', 'NSSharingService.m'], ['Foundation', 'QuartzCore', 'CoreGraphics','OpenGL','CoreServices','ImageIO','CoreText']),
    'PDFKit': (['PDFKit.m'], ['Foundation', 'AppKit']),
    'CoreAudioKit': (['AUGenericView.m'], ['AppKit', 'AudioUnit', 'CoreFoundation', 'Foundation']),
    'ImageCaptureCore': (['Camera.m'], ['Foundation', 'AppKit', 'CoreServices', 'CoreFoundation']),
    'GLUT': (['GLUT.m'], ['AppKit', 'OpenGL', 'Foundation']),
    'PlugInKit': (['PKHost.m','PKService.m'], ['Foundation','CoreFoundation']),
    'PackageKit': (['PKReceipt.m'], ['Foundation']),
    'ViewBridge': (['ViewBridge.m'], ['AppKit','Foundation','CoreFoundation','CoreGraphics']),
    'SceneKit': (['Scene.m', 'Renderer.m'], ['AppKit', 'Metal', 'QuartzCore', 'Foundation']),
    'MetalKit': (['MTKView.m','MTKTextureLoader.m'], ['AppKit','QuartzCore','Metal','Foundation','CoreGraphics','ImageIO','CoreFoundation']),
    '_LocationEssentials': (['Location.m'], ['Foundation']),
    'CoreLocation': (['LocationManager.m', 'Geocoder.m', 'Placemark.m', 'Region.m'], ['Foundation']),
    'CoreWLAN': (['WiFi.m'], ['Foundation']),
    'Photos': (['Photos.m'], ['AppKit','AVFoundation','Foundation','CoreMedia']),
    'AVKit': (['AVPlayerView.m'], ['AppKit','AVFoundation','Foundation','QuartzCore','CoreMedia','CoreVideo','CoreFoundation']),
    'PencilKit': (['PencilKit.m'], ['AppKit','Foundation','CoreGraphics']),
    'StoreKit': (['Review.m', 'ReceiptRequest.m', 'Commerce.m'], ['AppKit','Foundation']),
    'CloudKit': (['CloudKit.m'], ['Foundation']),
    'UserNotifications': (['UserNotifications.m'], ['Foundation', 'AppKit', 'CoreServices']),
    'WebKit': (['WKWordCompat.m', 'WebView.m', 'WebArchive.m', 'WKConfiguration.m', 'WKSessionTransport.m', 'WKWebsiteDataStore.m', 'WKURLSchemeTask.m', 'WKWebView.m'], ['AppKit', 'Foundation', 'CoreFoundation', 'CoreGraphics', 'CoreText']),
    'FinderSync': (['FinderSync.m'], ['AppKit', 'Foundation']),
    'JavaScriptCore': (['JavaScriptCore.S', 'JSStringCF.c', 'JSObjects.m'], ['CoreFoundation', 'Foundation']),
    'LDAP': (['LDAP.S'], []),
    'OpenCL': (['OpenCL.S'], []),
    'Cocoa': (['Cocoa.m'], []),
    # VLC's macosx plug-in has strong load commands for these two images and
    # no imports from their ordinals. Keep their API export sets empty.
    'AddressBook': (['AddressBook.m'], ['Foundation', 'CoreFoundation']),
    'ExceptionHandling': (['NSExceptionHandler.m'], ['Foundation']),
    'Kerberos': (['Kerberos.c'], []),
    'NetFS': ([], []),
    'Network': (['PathMonitor.m', 'NWPath.m'], ['Foundation']),
    # General Text Input Source APIs use the existing compositor keyboard map.
    'GameController': (['Keyboard.m','Controller.m'], ['Foundation', 'AppKit']),
    'Carbon': (['TIS.m', 'Events.m', 'KeyCaps.m', 'HIThemeText.m'], ['CoreServices','CoreFoundation','Foundation','AppKit','CoreText','CoreGraphics']),
}
REEXPORTS = {
    'CFNetwork': ('Foundation',),
    'CoreGraphics': ('ColorSync',),
    'AppKit': ('Foundation',),
    'QuartzCore': ('CoreImage',),
    'AVFoundation': ('AVFAudio',),
    'ApplicationServices': ('CoreGraphics','CoreText'),
    'Carbon': ('ApplicationServices','CoreServices'),
    'Cocoa': ('AppKit', 'Foundation', 'CoreData'),
    'CoreServices': ('CFNetwork', 'CoreFoundation'),
    'CoreLocation': ('_LocationEssentials',),
    'QuickLookUI': ('QuickLook',),
    'IOKit': ('SystemConfiguration',),
    'Quartz': ('QuartzCore', 'QuickLookUI', 'PDFKit'),
    'AudioToolbox': ('AudioUnit',),
}
PROBES = {
    'nsconnection': ('Foundation', '-fno-objc-arc'),
    'cfhost': ('CFNetwork', '-fno-objc-arc'),
    'platform_resource_values': ('CoreGraphics', '-fno-objc-arc'),
    'appkit_editor_primitives': ('AppKit', '-fno-objc-arc'),
    'appkit_editor_model': ('AppKit', '-fno-objc-arc'),
    'guest_target_auto': ('Foundation', '-fno-objc-arc'),
    'imageio_write_gif': ('ImageIO', '-fno-objc-arc'),
    'color_space_conversion': ('CoreGraphics', '-fno-objc-arc'),
    'bitmap_image_clip': ('CoreGraphics', '-fno-objc-arc'),
    'pointer_array': ('Foundation', '-fno-objc-arc'),
    'coremedia_arithmetic': ('CoreMedia', '-fno-objc-arc'),
    'coreml_values': ('CoreML', '-fno-objc-arc'),
    'process_thermal': ('Foundation', '-fno-objc-arc'),
    'cf_allocator_malloc': ('CoreFoundation', '-fno-objc-arc'),
    'soundanalysis_smoke': ('SoundAnalysis', '-fno-objc-arc'),
    'security_values': ('Security', '-fno-objc-arc'),
    'security_certificate': ('Security', '-fno-objc-arc'),
    'devicecheck_values': ('DeviceCheck', '-fno-objc-arc'),
    'avaudio_format_values': ('AVFAudio', '-fno-objc-arc'),
    'avaudio_pcm_data': ('AVFAudio', '-fno-objc-arc'),
    'avaudio_umbrella': ('AVFoundation', '-fno-objc-arc'),
    'nltokenizer': ('NaturalLanguage', '-fno-objc-arc'),
    'coredata_memory': ('CoreData', '-fno-objc-arc'),
    'coredata_accessors': ('CoreData', '-fno-objc-arc'),
    'coredata_undo': ('CoreData', '-fno-objc-arc'),
    'coredata_weak_registration': ('CoreData', '-fno-objc-arc'),
    'foundation_locks': ('Foundation', '-fno-objc-arc'),
    'iosurface_storage_contract': ('IOSurface', '-fno-objc-arc'),
    'nssound_api': ('AppKit', '-fno-objc-arc'),
    'nssound_routing': ('AppKit', '-fno-objc-arc'),
    'nssound_coding': ('AppKit', '-fno-objc-arc'),
    'nssound_archive': ('AppKit', '-fno-objc-arc'),
    'nssound_interop': ('AppKit', '-fno-objc-arc'),
    'nssound_native_objects': ('AppKit', '-fno-objc-arc'),
    'nssound_layout': ('AppKit', '-fno-objc-arc'),
    'sound_pasteboard': ('AppKit', '-fno-objc-arc'),
    'status_custom_view': ('AppKit', '-fno-objc-arc'),
    'guest_target_profile': ('Foundation', '-fno-objc-arc'),
    'guest_target_spawn': ('Foundation', '-fno-objc-arc'),
    'keyed_archive_writer': ('Foundation', '-fno-objc-arc'),
    'archive_null': ('Foundation', '-fno-objc-arc'),
    'scdynamic_store_snapshot': ('SystemConfiguration', '-fno-objc-arc'),
    'guest_identity': ('CoreFoundation', '-fno-objc-arc'),
    'files_reference': ('CoreServices', '-fno-objc-arc'),
    'segmented_layout': ('AppKit', '-fno-objc-arc'),
    'hud_window': ('AppKit', '-fno-objc-arc'),
    'table_alternating_appearance': ('AppKit', '-fno-objc-arc'),
    'main_menu_presentation': ('AppKit', '-fno-objc-arc'),
    'view_focus_ring': ('AppKit', '-fno-objc-arc'),
    'segmented_archive': ('AppKit', '-fno-objc-arc'),
    'tab_action': ('AppKit', '-fno-objc-arc'),
    'slider_keys': ('AppKit', '-fno-objc-arc'),
    'slider_archive': ('AppKit', '-fno-objc-arc'),
    'slider_metrics': ('AppKit', '-fno-objc-arc'),
    'sysctl_hardware': ('Foundation', '-fno-objc-arc'),
    'cf_proxy_snapshot': ('CoreServices', '-fno-objc-arc'),
    'cf_proxy_settings': ('CoreServices', '-fno-objc-arc'),
    'coreaudio': ('CoreAudio', '-fno-objc-arc'),
    'coreaudio_reconnect': ('CoreAudio', '-fno-objc-arc'),
    'audio_converter': ('AudioToolbox', '-fno-objc-arc'),
    'audio_unit_output': ('AudioUnit', '-fno-objc-arc'),
    'audio_unit_cancel': ('AudioUnit', '-fno-objc-arc'),
    'opengl_context': ('OpenGL', '-fno-objc-arc'),
    'opengl_view': ('AppKit', '-fno-objc-arc'),
    'opengl_surface': ('OpenGL', '-fno-objc-arc'),
    'videotoolbox_decode': ('VideoToolbox', '-fno-objc-arc'),
    'videotoolbox_hevc': ('VideoToolbox', '-fno-objc-arc'),
    'pixel_transfer': ('VideoToolbox', '-fno-objc-arc'),
    'videotoolbox_delayed': ('VideoToolbox', '-fno-objc-arc'),
    'videotoolbox_policy': ('VideoToolbox', '-fno-objc-arc'),
    'appkit_event_pump': ('AppKit', '-fno-objc-arc'),
    'event_batch': ('AppKit', '-fno-objc-arc'),
    'display_link': ('CoreVideo', '-fno-objc-arc'),
    'status_item': ('AppKit', '-fno-objc-arc'),
    'toolbar': ('AppKit', '-fno-objc-arc'),
    'window_toolbar_semantics': ('AppKit', '-fno-objc-arc'),
    'control_content_layout': ('AppKit', '-fno-objc-arc'),
    'view_reparent_layout': ('AppKit', '-fno-objc-arc'),
    'secure_shadow': ('AppKit', '-fno-objc-arc'),
    'desktop_services': ('AppKit', '-fno-objc-arc'),
    'pasteboard': ('AppKit', '-fno-objc-arc'),
    'outline': ('AppKit', '-fno-objc-arc'),
    'text_layout': ('AppKit', '-fno-objc-arc'),
    'cocoa_compatibility': ('AppKit', '-fno-objc-arc'),
    'perf_text_preparation': ('AppKit', '-fno-objc-arc'),
    'textview_wrapping': ('AppKit', '-fno-objc-arc'),
    'appkit_image': ('AppKit', '-fno-objc-arc'),
    'appkit_hidpi': ('AppKit', '-fno-objc-arc'),
    'tab_nib': ('AppKit', '-fno-objc-arc'),
    'control_input': ('AppKit', '-fobjc-arc'),
    'number_formatter_archive': ('Foundation', '-fno-objc-arc'),
    'legacy_formatter': ('AppKit', '-fno-objc-arc'),
    'key_view': ('AppKit', '-fno-objc-arc'),
    'nib_bindings': ('AppKit', '-fno-objc-arc'),
    'nib_awake_identity': ('AppKit', '-fno-objc-arc'),
    'array_controller': ('AppKit', '-fno-objc-arc'),
    'popup_archive': ('AppKit', '-fno-objc-arc'),
    'matrix_archive': ('AppKit', '-fno-objc-arc'),
    'matrix_replace': ('AppKit', '-fno-objc-arc'),
    'action_cell_archive': ('AppKit', '-fno-objc-arc'),
    'box_title': ('AppKit', '-fno-objc-arc'),
    'window_chrome': ('AppKit', '-fno-objc-arc'),
    'window_alpha': ('AppKit', '-fno-objc-arc'),
    'box_paint': ('AppKit', '-fno-objc-arc'),
    'tab_geometry': ('AppKit', '-fno-objc-arc'),
    'button_cells': ('AppKit', '-fno-objc-arc'),
    'alert_geometry': ('AppKit', '-fno-objc-arc'),
    'button_attributed_title': ('AppKit', '-fno-objc-arc'),
    'disclosure_buttons': ('AppKit', '-fno-objc-arc'),
    'button_image_scaling': ('AppKit', '-fno-objc-arc'),
    'menu_archive': ('AppKit', '-fno-objc-arc'),
    'status_menu_popup': ('AppKit', '-fno-objc-arc'),
    'alignment_rect': ('AppKit', '-fno-objc-arc'),
    'layout_spacing': ('AppKit', '-fno-objc-arc'),
    'layout_alignment': ('AppKit', '-fno-objc-arc'),
    'font_fallback': ('AppKit', '-fno-objc-arc'),
    'combo_box': ('AppKit', '-fno-objc-arc'),
    'gpu_canvas': ('AppKit', '-fno-objc-arc'),
    'gpu_draw_batch': ('AppKit', '-fno-objc-arc'),
    'gpu_images': ('AppKit', '-fno-objc-arc'),
    'gpu_gradients': ('AppKit', '-fno-objc-arc'),
    'gpu_rect_clips': ('AppKit', '-fno-objc-arc'),
    'image_uniform': ('AppKit', '-fno-objc-arc'),
    'appkit_appearance': ('AppKit', '-fno-objc-arc'),
    'table_templates': ('AppKit', '-fno-objc-arc'),
    'table_collaborators': ('AppKit', '-fno-objc-arc'),
    'table_header': ('AppKit', '-fno-objc-arc'),
    'sort_indicators': ('AppKit', '-fno-objc-arc'),
    'open_control_metrics': ('AppKit', '-fno-objc-arc'),
    'table_corner': ('AppKit', '-fno-objc-arc'),
    'gradient': ('AppKit', '-fno-objc-arc'),
    'font_panel': ('AppKit', '-fno-objc-arc'),
    'recent_documents': ('AppKit', '-fno-objc-arc'),
    'animation_context': ('AppKit', '-fno-objc-arc'),
    'view_animation': ('AppKit', '-fno-objc-arc'),
    'workspace': ('AppKit', '-fno-objc-arc'),
    'calendar_allocator': ('CoreFoundation', '-fno-objc-arc'),
    'foundation_services': ('Foundation', '-fno-objc-arc'),
    'defaults_controller': ('AppKit', '-fno-objc-arc'),
    'legacy_download': ('Foundation', '-fno-objc-arc'),
    'xml_document': ('Foundation', '-fno-objc-arc'),
    'xml_parser': ('Foundation', '-fno-objc-arc'),
    'invocation': ('Foundation', '-fno-objc-arc'),
    'exception_raise': ('Foundation', '-fno-objc-arc'),
    'foundation_callbacks': ('Foundation', '-fno-objc-arc'),
    'condition_lock': ('Foundation', '-fno-objc-arc'),
    'scripting_get': ('Foundation', '-fno-objc-arc'),
    'file_coordination': ('Foundation', '-fno-objc-arc'),
    'mdquery_live': ('CoreServices', '-fno-objc-arc'),
    'mdquery_catalog': ('CoreServices', '-fno-objc-arc'),
    'pdfkit_text': ('PDFKit', '-fno-objc-arc'),
    'sparkle_support': ('CoreServices', '-fno-objc-arc'),
    'layer_tree': ('QuartzCore', '-fno-objc-arc'),
    'script_target': ('ScriptingBridge', '-fno-objc-arc'),
    'webview': ('WebKit', '-fno-objc-arc'),
    'web_archive': ('WebKit', '-fno-objc-arc'),
    'security_encoding': ('Security', '-fno-objc-arc'),
    'keychain_callbacks': ('Security', '-fno-objc-arc'),
    'accessibility_client': ('ApplicationServices', '-fno-objc-arc'),
    'finder_sync': ('FinderSync', '-fno-objc-arc'),
    'iokit_matching': ('IOKit', '-fno-objc-arc'),
    'iokit_registry': ('IOKit', '-fno-objc-arc'),
    'power_assertions': ('IOKit', '-fno-objc-arc'),
    'capture_devices': ('AVFoundation', '-fno-objc-arc'),
    'carbon_load': ('Carbon', '-fno-objc-arc'),
    'cocoa_umbrella': ('Cocoa', '-fno-objc-arc'),
    'foundation_pool': ('Foundation', '-fno-objc-arc'),
    'foundation_strings': ('Foundation', '-fobjc-arc'),
    'foundation_values': ('Foundation', '-fobjc-arc'),
    'objc_cocoa_forward': ('Foundation', '-fobjc-arc'),
    'foundation_thread': ('Foundation', '-fobjc-arc'),
    'mutable_array_sort': ('Foundation', '-fno-objc-arc'),
    'foundation_collections': ('Foundation', '-fobjc-arc'),
    'cf_constant_strings': ('CoreFoundation', '-fno-objc-arc'),
    'cf_nsrunloop': ('CoreFoundation', '-fno-objc-arc'),
    'cf_file_descriptor': ('CoreFoundation', '-fno-objc-arc'),
    'cf_message_port': ('CoreFoundation', '-fno-objc-arc'),
    'apple_event_build': ('CoreServices', '-fno-objc-arc'),
    'cf_text_values': ('CoreFoundation', '-fno-objc-arc'),
    'cf_dictionary': ('CoreFoundation', '-fno-objc-arc'),
    'cf_number_cache': ('CoreFoundation', '-fno-objc-arc'),
    'cg_font_data': ('CoreGraphics', '-fno-objc-arc'),
    'coretext_font': ('CoreText', '-fno-objc-arc'),
    'coretext_character_set': ('CoreText', '-fno-objc-arc'),
    'coretext_layout': ('CoreText', '-fno-objc-arc'),
    'runloop_fairness': ('CoreFoundation', '-fno-objc-arc'),
    'runloop_dispatch_wake': ('CoreFoundation', '-fno-objc-arc'),
    'runloop_dispatch_nested': ('CoreFoundation', '-fno-objc-arc'),
    'cf_bundle_version': ('CoreFoundation', '-fno-objc-arc'),
    'foundation_runloop': ('Foundation', '-fobjc-arc'),
    'foundation_notifications': ('Foundation', '-fobjc-arc'),
    'notification_queue': ('Foundation', '-fno-objc-arc'),
    'foundation_storage': ('Foundation', '-fobjc-arc'),
    'foundation_observing': ('Foundation', '-fobjc-arc'),
    'foundation_text': ('Foundation', '-fobjc-arc'),
    'foundation_serialization': ('Foundation', '-fobjc-arc'),
    'foundation_urls': ('Foundation', '-fobjc-arc'),
    'foundation_files': ('Foundation', '-fobjc-arc'),
    'document_types': ('AppKit', '-fobjc-arc'),
    'foundation_bundle': ('Foundation', '-fobjc-arc'),
    'foundation_archive': ('Foundation', '-fobjc-arc'),
    'decimal_archive': ('Foundation', '-fno-objc-arc'),
    'locale_archive': ('Foundation', '-fno-objc-arc'),
    'foundation_attributes': ('Foundation', '-fobjc-arc'),
    'attributed_archive': ('AppKit', '-fno-objc-arc'),
    'html_import': ('AppKit', '-fno-objc-arc'),
    'text_hard_breaks': ('AppKit', '-fno-objc-arc'),
    'foundation_predicate': ('Foundation', '-fobjc-arc'),
    'foundation_formatters': ('Foundation', '-fobjc-arc'),
    'foundation_graphemes': ('Foundation', '-fobjc-arc'),
    'foundation_task': ('Foundation', '-fobjc-arc'),
    'foundation_network': ('Foundation', '-fobjc-arc'),
    'foundation_appleevent': ('Foundation', '-fobjc-arc'),
    'foundation_distributed': ('Foundation', '-fobjc-arc'),
    'foundation_streams': ('Foundation', '-fobjc-arc'),
    'appkit_nib': ('AppKit', '-fobjc-arc'),
    'main_menu_nib': ('AppKit', '-fno-objc-arc'),
    'nib_resources': ('AppKit', '-fno-objc-arc'),
    'nib_layout': ('AppKit', '-fno-objc-arc'),
    'search_field': ('AppKit', '-fno-objc-arc'),
    'window_state': ('AppKit', '-fno-objc-arc'),
    'window_validation': ('AppKit', '-fno-objc-arc'),
    'window_template_flags': ('AppKit', '-fno-objc-arc'),
    'window_deactivate': ('AppKit', '-fno-objc-arc'),
    'closed_window_keys': ('AppKit', '-fno-objc-arc'),
    'window_layout': ('AppKit', '-fno-objc-arc'),
    'appkit_controllers': ('AppKit', '-fobjc-arc'),
    'window_controller_autosave': ('AppKit', '-fno-objc-arc'),
    'appkit_widgets': ('AppKit', '-fobjc-arc'),
    'appkit_editing': ('AppKit', '-fobjc-arc'),
    'textfield_rich_policy': ('AppKit', '-fno-objc-arc'),
    'appkit_popup': ('AppKit', '-fobjc-arc'),
    'appkit_paths': ('AppKit', '-fobjc-arc'),
    'appkit_table': ('AppKit', '-fobjc-arc'),
    'panel_table_actions': ('AppKit', '-fno-objc-arc'),
    'appkit_views': ('AppKit', '-fobjc-arc'),
    'appkit_dialogs': ('AppKit', '-fobjc-arc'),
    'appkit_responder': ('AppKit', '-fobjc-arc'),
    'appkit_events': ('AppKit', '-fobjc-arc'),
    'appkit_application': ('AppKit', '-fobjc-arc'),
    'appkit_controls': ('AppKit', '-fobjc-arc'),
    'appkit_layout': ('AppKit', '-fobjc-arc'),
    'scroll_autohide': ('AppKit', '-fno-objc-arc'),
    'scroll_coordinate_semantics': ('AppKit', '-fno-objc-arc'),
    'foundation_netservices': ('Foundation', '-fno-objc-arc'),
    'netservice_callbacks': ('Foundation', '-fno-objc-arc'),
    'appkit_wayland': ('AppKit', '-fobjc-arc'),
}

def framework_build_order():
    """FRAMEWORKS is authored grouped by area. Linking every framework needs
    its dependencies and re-exports already built, so iterate in a stable
    topological order instead of trusting the literal dictionary order."""
    remaining=list(FRAMEWORKS)
    order=[]
    placed=set()
    while remaining:
        progressed=False
        for name in list(remaining):
            needs=[d for d in FRAMEWORKS[name][1] if d in FRAMEWORKS]
            needs+=[d for d in REEXPORTS.get(name,()) if d in FRAMEWORKS]
            if all(d in placed for d in needs):
                remaining.remove(name);placed.add(name);order.append(name);progressed=True
        if not progressed:
            raise ValueError('Cyclic framework dependencies: '+', '.join(remaining))
    return order

def qr_decoder(root):
    recipe = json.loads((root / 'third_party/recipes/quirc.json').read_text())
    directory = root / '.cache/sources' / recipe['source_directory'] / 'lib'
    if not (directory / 'quirc.h').is_file():
        raise ValueError('Prepare Core Image QR decoding with python3 tools/fetch_sources.py quirc')
    return directory, recipe['sources']


def write_packagekit_resources(bundle, version):
    resources = version / 'Resources'
    resources.mkdir(exist_ok=True)
    (resources / 'Info.plist').write_bytes(plistlib.dumps({
        'CFBundleExecutable': 'PackageKit',
        'CFBundleIdentifier': 'com.apple.PackageKit',
        'CFBundlePackageType': 'FMWK',
        'CFBundleVersion': '434.0',
    }))
    if not (bundle / 'Resources').is_symlink():
        (bundle / 'Resources').symlink_to('Versions/Current/Resources')


def build_frameworks(root, build, compile_file, run, linker, system, objc_runtime, objc_headers, mbedtls_source=None, soundanalysis=None, only_frameworks=None, zlib_source=None, lcms=None, libxml2_source=None, stage_swift_frameworks=False, stage_coreml=False, swift_network=False):
    if only_frameworks is None:
        generate_grapheme_table(root, build)
        generate_suffix_table(root, build)
    elif not set(only_frameworks).issubset(FRAMEWORKS):
        raise ValueError('Unknown incremental framework: ' + ', '.join(sorted(set(only_frameworks) - FRAMEWORKS.keys())))
    dest = build / 'runtime/System/Library/Frameworks'
    staged = build / 'guest-bootstrap/System/Library/Frameworks'
    staged_names = {'Foundation', 'CoreGraphics', 'AppKit', 'CloudKit', 'CoreData'} if stage_swift_frameworks else set()
    if stage_coreml:
        staged_names.add('CoreML')
    framework_search = (['-F', str(staged)] if staged_names else []) + ['-F', str(dest)]
    flags = ['-I', str(objc_headers), '-I', str(build/'dispatch-source'), '-fblocks', '-fobjc-exceptions', '-fexceptions',
             '-funwind-tables', '-fobjc-weak']
    images = {}
    for name in framework_build_order():
        if name == 'Network' and swift_network:
            continue
        sources, dependencies = FRAMEWORKS[name]
        private = name in PRIVATE_FRAMEWORKS
        framework_dest = build / 'runtime/System/Library/PrivateFrameworks' if private else dest
        if name in staged_names:
            framework_dest = staged
        bundle = framework_dest / (name + '.framework')
        letter = 'A' if name in ('CoreData', 'CoreFoundation', 'CFNetwork', 'CoreServices', 'Cocoa', 'Carbon', 'IOKit', 'CoreVideo', 'CoreGraphics', 'CoreText', 'ApplicationServices', 'Security', 'QuartzCore', 'ScriptingBridge', 'SystemConfiguration', 'CoreAudio', 'OpenGL', 'AVFoundation', 'AVFAudio', 'WebKit', 'CoreMedia', 'VideoToolbox', 'IOSurface', 'AddressBook','AudioToolbox','AudioUnit','Metal','MetalKit','MetalPerformanceShaders','UniformTypeIdentifiers','NaturalLanguage','SoundAnalysis','StoreKit','MLCompute','CoreML','Vision','iTunesLibrary') else 'C'
        if private or name in ('AVKit', 'ServiceManagement', 'LocalAuthentication', 'CoreBluetooth', 'IOBluetooth', 'CoreMIDI', 'MediaAccessibility', 'MediaPlayer', 'SecurityInterface', 'ForceFeedback', 'CryptoTokenKit', 'SceneKit', 'JavaScriptCore', 'LDAP', 'GSS', 'AGL', 'PencilKit', 'QuickLook', 'QuickLookThumbnailing', 'PDFKit', 'CoreTelephony', 'GLKit', 'QuickLookUI', 'Quartz', 'Photos', 'GLUT', 'OpenCL', '_LocationEssentials', 'CoreLocation', 'CoreWLAN', 'CoreAudioKit', 'ImageCaptureCore', 'Accelerate', 'OpenDirectory', 'DiskArbitration', 'MediaToolbox', 'CoreMediaIO', 'ImageIO', 'CoreImage', 'Cinematic', 'MetalPerformanceShadersGraph', 'ColorSync', 'GameController', 'MultipeerConnectivity', 'UserNotifications', 'CloudKit', 'FinderSync'):
            letter = 'A'
        if name in ('AuthenticationServices', 'SafariServices', 'DeviceCheck', 'Speech', 'OSLog', 'MetalFX', 'ScreenCaptureKit', 'BackgroundAssets',
                    'EventKit', 'Contacts', 'MapKit', 'VisionKit',
                    'Hypervisor', 'SpriteKit', 'GameplayKit', 'ModelIO',
                    'MetricKit', 'FileProvider', 'CoreHaptics', 'ExceptionHandling', 'Kerberos', 'NetFS', 'Network', 'VideoDecodeAcceleration'):
            letter = 'A'
        version = bundle / 'Versions' / letter
        image = version / name
        if only_frameworks is not None and name not in only_frameworks:
            if image.is_file():
                images[name] = image
            continue
        version.mkdir(parents=True, exist_ok=True)
        install_name = ('/System/Library/PrivateFrameworks/' if private else '/System/Library/Frameworks/') + str(image.relative_to(framework_dest))
        compile_flags = flags + ['-fobjc-arc' if name == 'UserNotifications' else '-fno-objc-arc']
        link_flags = []
        if name == 'CoreVideo':
            gl_stub = build/'guest-objects/libCVGLHost.tbd'
            gl_stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                               "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                               "  - archs: [ x86_64 ]\n    symbols: [ _mine_host_cgl_cv_texture_write, "
                               "_mine_host_cgl_cv_texture_import, _mine_host_cgl_cv_texture_release ]\n...\n")
            link_flags.append(str(gl_stub))
        if name in ('IOSurface','QuartzCore'):
            compile_flags += ['-I', str(build/'dispatch-source')]
        if name == 'IOSurface':
            surface_host = build/'guest-objects/libIOSurfaceHost.tbd'
            surface_host.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                                    "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                                    "  - archs: [ x86_64 ]\n    symbols: [ _mine_host_metal_surface_memory_create, "
                                    "_mine_host_metal_surface_memory_wait, _mine_host_metal_surface_memory_release ]\n...\n")
            link_flags.append(str(surface_host))
        if name in ('MetalPerformanceShaders','MetalPerformanceShadersGraph'):
            compile_flags += ['-I', str(root/'experimental/metal/include')]
        if name == 'Metal':
            link_flags.append(str(system.parent/'system/libdispatch.dylib'))
            compile_flags += ['-I', str(root/'experimental/metal/include')]
            text = (root/'sdk/include/mine/metal_abi.h').read_text() + (root/'src/frameworks/Metal/MetalHost.c').read_text()
            native_symbols=sorted(set(re.findall(r'mine_host_metal_\w+',text)))
            native_stub=build/'guest-objects/libMetalHost.tbd'
            native_stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\ninstall-name: '/usr/lib/mine/libHost.dylib'\nexports:\n  - archs: [ x86_64 ]\n    symbols: [ "+', '.join('_'+x for x in native_symbols)+" ]\n...\n")
            link_flags += [str(native_stub)]
        if name == 'CoreWLAN':
            wifi_stub = build/'guest-objects/libWiFiHost.tbd'
            wifi_stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\ninstall-name: '/usr/lib/mine/libHost.dylib'\nexports:\n  - archs: [ x86_64 ]\n    symbols: [ _mine_host_wifi_interfaces ]\n...\n")
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0',
                           '-current_version', '1.0', str(wifi_stub)]
        if name in ('MediaToolbox', 'AGL', 'CloudKit'):
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0']
        if name == 'IOKit':
            link_flags.append(str(system.parent / 'libiconv.2.dylib'))
        if name == 'GameController':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent/'system/libdispatch.dylib')]
        if name == 'Carbon':
            link_flags += ['-compatibility_version', '2.0', '-current_version', '2.0']
        if name in ('Carbon', 'GameController'):
            tis_stub=build/'guest-objects/libTISHost.tbd'
            tis_stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\ninstall-name: '/usr/lib/mine/libHost.dylib'\nexports:\n  - archs: [ x86_64 ]\n    symbols: [ _mine_host_window_keyboard_snapshot ]\n...\n")
            link_flags.append(str(tis_stub))
        if name in ('CoreData', 'AppKit', 'Photos', 'Cinematic', 'SystemConfiguration', 'CoreFoundation', 'IOKit', 'LocalAuthentication', 'CoreBluetooth', 'IOBluetooth', 'CoreMIDI', 'CryptoTokenKit'):
            compile_flags += ['-I', str(build/'dispatch-source')]
            link_flags.append(str(system.parent/'system/libdispatch.dylib'))
        if name == 'MultipeerConnectivity':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent/'system/libdispatch.dylib')]
        if name in ('MediaPlayer', 'Vision', 'AuthenticationServices'):
            link_flags += ['-compatibility_version', '1.0', '-current_version', '1.0']
        if name == 'AuthenticationServices':
            compile_flags += ['-I', str(build/'dispatch-source')]
            link_flags += [str(system.parent/'system/libdispatch.dylib')]
        if name == 'SafariServices':
            link_flags += ['-compatibility_version', '535.0', '-current_version', '535.0']
        if name == 'Cinematic':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent/'system/libsystem_m.dylib')]
        if name == 'Photos':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent/'system/libsystem_m.dylib')]
        if name == 'PackageKit':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '434.0']
        if name == 'CoreAnalytics':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0']
        if name == 'SoundAnalysis':
            compile_flags += ['-I', str(build/'dispatch-source')]
            link_flags += ['-no_implicit_dylibs', str(system.parent/'system/libdispatch.dylib')]
        if name == 'SceneKit':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0', str(system.parent/'system/libsystem_m.dylib'), str(system.parent/'system/libsystem_blocks.dylib')]
        if name == 'CoreML':
            link_flags += ['-no_implicit_dylibs', str(system.parent/'system/libdispatch.dylib'),
                           str(system.parent/'system/libsystem_m.dylib')]
        if name == 'PencilKit':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent / 'system/libsystem_m.dylib')]
        if name == 'UserNotifications':
            abi = (root/'sdk/include/mine/notification_abi.h').read_text()
            symbols = sorted(set(re.findall(r'\bmine_host_notification_\w+(?=\()', abi)))
            stub = build/'guest-objects/libUserNotificationsHost.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join('_'+symbol for symbol in symbols) + " ]\n...\n")
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(stub), str(system.parent/'system/libdispatch.dylib')]
        if name in ('JavaScriptCore', 'LDAP', 'OpenCL', 'GSS'):
            family = 'jsc' if name == 'JavaScriptCore' else name.lower()
            api = (root/'sdk/include/mine'/f'{family}_exports.inc').read_text()
            symbols = re.findall(rf'^MINE_{family.upper()}_EXPORT\(([A-Za-z_]\w*)\)$', api, re.M)
            if not symbols or symbols != sorted(set(symbols)):
                raise ValueError(f'{name} C API export list must be sorted and unique')
            stub = build/'guest-objects'/f'lib{name}Host.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join(f'_mine_host_{family}_{symbol}' for symbol in symbols) + " ]\n...\n")
            link_flags += ['-no_implicit_dylibs', str(stub)]
            if name in ('JavaScriptCore', 'OpenCL', 'GSS'):
                link_flags += ['-compatibility_version', '1.0', '-current_version', '1.0']
        if name in ('DeviceCheck', 'OSLog', 'MetalFX', 'BackgroundAssets',
                    'EventKit', 'Contacts', 'MapKit', 'VisionKit',
                    'SpriteKit', 'GameplayKit', 'ModelIO',
                    'MetricKit', 'FileProvider', 'CoreHaptics'):
            compile_flags += ['-I', str(build/'dispatch-source')]
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           str(system.parent/'system/libdispatch.dylib'), str(system.parent/'system/libsystem_m.dylib')]
        if name in ('EventKit', 'Contacts', 'DeviceCheck', 'FileProvider'):
            compile_flags += ['-I', str(build/'sqlite-source')]
            link_flags.append(str(system.parent/'libsqlite3.dylib'))
        if name == 'Speech':
            abi = (root/'sdk/include/mine/speech_recognition_abi.h').read_text()
            symbols = sorted(set(re.findall(r'\bmine_host_asr_\w+(?=\()', abi)))
            stub = build/'guest-objects/libSpeechHost.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join('_'+symbol for symbol in symbols) + " ]\n...\n")
            link_flags.append(str(stub))
        if name == 'Hypervisor':
            hv_stub = build/'guest-objects/libHypervisorHost.tbd'
            hv_stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                               "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                               "  - archs: [ x86_64 ]\n    symbols: [ _mine_host_hv_vm_create, _mine_host_hv_vm_destroy, "
                               "_mine_host_hv_vm_map, _mine_host_hv_vm_unmap, _mine_host_hv_vm_protect, "
                               "_mine_host_hv_vcpu_create, _mine_host_hv_vcpu_destroy, _mine_host_hv_vcpu_run, "
                               "_mine_host_hv_vcpu_read_register, _mine_host_hv_vcpu_write_register, "
                               "_mine_host_hv_vcpu_get_exit_reason, _mine_host_hv_capability ]\n...\n")
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0', str(hv_stub)]
        if name in ('AVFoundation','CoreGraphics','ScreenCaptureKit','CoreMediaIO'):
            abi = ''.join((root/'sdk/include/mine'/header).read_text() for header in ('asset_reader_abi.h', 'asset_export_abi.h', 'capture_abi.h', 'screen_capture_abi.h'))
            symbols = sorted(set(re.findall(r'\bmine_host_(?:asset_(?:reader|export)|capture)_\w+(?=\()', abi)))
            stub = build/'guest-objects/libAssetReaderHost.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join('_'+symbol for symbol in symbols) + " ]\n...\n")
            link_flags += [str(stub), str(system.parent/'system/libdispatch.dylib')]
        if name == 'QuartzCore':
            link_flags += ['-no_implicit_dylibs', str(system.parent/'system/libdispatch.dylib'),
                           str(system.parent/'system/libsystem_m.dylib'),
                           str(system.parent/'system/libsystem_blocks.dylib')]
        if name == 'CoreData':
            compile_flags += ['-I', str(build/'sqlite-source')]
            link_flags.append(str(system.parent/'libsqlite3.dylib'))
        if name == 'Foundation':
            if libxml2_source is None:
                raise ValueError('Foundation XMLParser requires the locked guest libxml2 source')
            compile_flags += ['-I', str(build/'guest-libxml2'), '-I', str(libxml2_source/'include')]
            compile_flags += ['-DU_DISABLE_RENAMING=1', '-I', str(build / 'framework-tables'), '-I', str(build / 'icu-source/icuSources/common'),
                              '-I', str(build / 'icu-source/icuSources/i18n'),
                              '-I', str(build / 'dispatch-source')]
            # One class address for Clang's static descriptors, in every guest image.
            link_flags = [str(system.parent / 'libicucore.A.dylib'), str(system.parent/'libxml2.2.dylib'),
                          '-alias', '_OBJC_CLASS_$_NSConstantString', '___CFConstantStringClassReference']
            # Legacy Foundation notifications use the same native desktop transport.
            abi = (root/'sdk/include/mine/notification_abi.h').read_text()
            symbols = sorted(set(re.findall(r'\bmine_host_notification_\w+(?=\()', abi)))
            stub = build/'guest-objects/libUserNotificationsHost.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join('_'+symbol for symbol in symbols) + " ]\n...\n")
            link_flags.append(str(stub))
        if name == 'CoreFoundation':
            compile_flags += ['-DU_DISABLE_RENAMING=1', '-I', str(build/'icu-source/icuSources/common'),
                              '-I', str(build/'icu-source/icuSources/i18n')]
            link_flags.append(str(system.parent/'libicucore.A.dylib'))
            for symbol in (root/'src/frameworks/CoreFoundation/foundation-reexports.list').read_text().splitlines():
                if symbol and not symbol.startswith('#'):
                    link_flags += ['-u', symbol]
            link_flags += ['-exported_symbols_list', str(root / 'src/frameworks/CoreFoundation/exports.list')]
        if name == 'CoreGraphics':
            compile_flags += ['-DU_DISABLE_RENAMING=1', '-I', str(build/'icu-source/icuSources/common')]
            link_flags += [str(system.parent/'system/libsystem_m.dylib'), str(system.parent/'libicucore.A.dylib')]
        if name == 'CoreText':
            font_host = build/'guest-objects/libFontRegistrationHost.tbd'
            font_host.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                                 "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                                 "  - archs: [ x86_64 ]\n    symbols: [ _mine_host_font_register_file, _mine_host_font_unregister_file, _mine_host_font_file_fixed_pitch ]\n...\n")
            link_flags.append(str(font_host))
        if name in ('CoreAudio', 'AudioToolbox'):
            link_flags += [str(system.parent/'system/libdispatch.dylib'),str(system.parent/'system/libsystem_blocks.dylib')]
        if name == 'AVFAudio':
            compile_flags += ['-I', str(build/'dispatch-source')]
            link_flags += [str(system.parent/'system/libdispatch.dylib'), str(system.parent/'system/libsystem_m.dylib')]
        if name == 'AppKit':
            link_flags.append(str(system.parent/'libcompression.dylib'))
        if name == 'WebKit':
            compile_flags += ['-I', str(build/'guest-libxml2'), '-I', str(libxml2_source/'include')]
            link_flags.append(str(system.parent/'libxml2.2.dylib'))
        if name == 'AudioToolbox':
            link_flags += [str(system.parent/'system/libsystem_m.dylib')]
        if name in ('CoreText', 'NaturalLanguage'):
            compile_flags += ['-DU_DISABLE_RENAMING=1', '-I', str(build / 'icu-source/icuSources/common'),
                              '-I', str(root / 'src/text'), '-I', str(build / 'framework-tables')]
            link_flags.append(str(system.parent / 'libicucore.A.dylib'))
        if name == 'CoreServices':
            compile_flags += ['-I', str(build/'sqlite-source')]
            link_flags.append(str(system.parent/'libsqlite3.dylib'))
            abi = (root/'sdk/include/mine/fsevents_abi.h').read_text()
            symbols = sorted(set(re.findall(r'\bmine_host_fsevents_\w+(?=\()', abi)))
            stub = build/'guest-objects/libFSEventsHost.tbd'
            stub.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                            "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                            "  - archs: [ x86_64 ]\n    symbols: [ "
                            + ', '.join('_'+symbol for symbol in [*symbols, 'mine_host_asset_reader_metadata']) + " ]\n...\n")
            link_flags += [str(build/'guest-objects/libLoginHost.tbd'), str(stub),
                           str(system.parent/'system/libdispatch.dylib'), str(system.parent/'libicucore.A.dylib')]
            link_flags += ['-compatibility_version', '1.0', '-current_version', '1.0']
            link_flags += ['-exported_symbols_list',str(root/'src/frameworks/CoreServices/exports.list'),
                           str(system.parent/'system/libsystem_m.dylib')]
        if name == 'Network':
            link_flags += [str(system.parent/'system/libdispatch.dylib')]
        if name == 'DiskArbitration':
            link_flags += ['-compatibility_version', '1.0', '-current_version', '1.0',
                           '-exported_symbols_list', str(root/'src/frameworks/DiskArbitration/exports.list')]
        if name == 'Accelerate':
            lapack_host = build / 'guest-objects/libLapackHost.tbd'
            lapack_host.write_text("--- !tapi-tbd-v3\narchs: [ x86_64 ]\nplatform: macosx\n"
                                   "install-name: '/usr/lib/mine/libHost.dylib'\nexports:\n"
                                   "  - archs: [ x86_64 ]\n    symbols: [ _mine_host_lapack, _mine_host_lapack64, _mine_host_dgemv, _mine_host_sgemm ]\n...\n")
            link_flags += [str(lapack_host), str(system.parent/'system/libsystem_m.dylib')]
        if name == 'ImageIO':
            if zlib_source is None:
                raise ValueError('ImageIO requires the locked guest zlib source')
            compile_flags += ['-I', str(zlib_source), '-fno-strict-aliasing']
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           '-exported_symbols_list', str(root/'src/frameworks/ImageIO/exports.list'),
                           str(system.parent/'libz.1.dylib')]
        if name == 'CoreImage':
            qr_directory, qr_sources = qr_decoder(root)
            compile_flags += ['-I', str(qr_directory)]
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0.1', '-current_version', '7.0']
        if name in ('CoreGraphics', 'ColorSync'):
            if lcms is None:
                raise ValueError(name + ' requires the locked MIT Little CMS source build')
            include, archive = lcms
            compile_flags += ['-I', str(root/'src/frameworks/ColorSync/compat'), '-I', str(include)]
            # Already-built Swift/Foundation dependencies may reexport a prior
            # CoreGraphics. Bind the authored color engine to its real static
            # definitions, rather than accidentally importing our old image.
            link_flags += ['-force_load', str(archive), str(system.parent/'system/libsystem_m.dylib')]
        if name == 'ColorSync':
            link_flags += ['-no_implicit_dylibs', '-compatibility_version', '1.0', '-current_version', '1.0',
                           '-exported_symbols_list', str(root/'src/frameworks/ColorSync/exports.list')]
        if name in ('QuickLook', 'QuickLookUI', 'Quartz', 'GLUT', 'CoreAudioKit', 'ImageCaptureCore', 'OpenDirectory'):
            link_flags += ['-compatibility_version', '1.0']
        if name in ('GLUT', 'Quartz', 'CoreAudioKit', 'ImageCaptureCore', 'OpenDirectory'):
            link_flags += ['-current_version', '1.0']
        if name in ('_LocationEssentials', 'CoreLocation'):
            link_flags += ['-compatibility_version', '1.0', '-current_version',
                           '3077.0.4' if name == 'CoreLocation' else '1.0',
                           str(system.parent/'system/libsystem_m.dylib')]
        for framework in REEXPORTS.get(name, ()):
            link_flags += ['-reexport_library', str(images[framework])]
        if name == 'Security':
            # The normal source target preserves the complete certificate/CSSM
            # closure; never substitute a values-only or prebuilt framework.
            objects = build_security_objects(root, build, compile_file, mbedtls_source, objc_headers)
            link_flags += ['-exported_symbols_list', str(root/'src/frameworks/Security/exports.list'),
                           str(build/'guest-objects/libSecretHost.tbd'), str(system.parent/'system/libunwind.dylib')]
        else:
            objects = []
            if name == 'CoreImage':
                objects.extend(compile_file(qr_directory / file, 'CoreImage-quirc-' + Path(file).stem,
                               extra=['-std=c11', '-fvisibility=hidden']) for file in qr_sources)
            for file in sources:
                cpp = file.endswith('.mm')
                options = compile_flags + (['-std=c++20'] if cpp else []) if file.endswith(('.m', '.mm')) else []
                # The public geometry headers share LP64 scalar definitions
                # with the C-compatible objc runtime header, including in C.
                if file.endswith('.c'):
                    options += ['-I', str(objc_headers)]
                if (name, file) in (('CoreAudio', 'AudioListener.c'), ('AudioToolbox', 'AUListener.c')):
                    options += ['-I', str(build/'dispatch-source'), '-I', str(build/'dispatch-source/src/BlocksRuntime'), '-fblocks']
                if file == 'GSSWordCompat.c':
                    options += ['-fblocks']
                if name == 'CoreServices' and file == 'UnicodeUtilities.c':
                    options += ['-DU_DISABLE_RENAMING=1',
                                '-I', str(build/'icu-source/icuSources/common'),
                                '-I', str(build/'icu-source/icuSources/i18n')]
                if name == 'StoreKit' and file in ('ReceiptRequest.m','Commerce.m'):
                    options += ['-fobjc-arc']
                if name == 'AVFoundation' and file == 'AssetReader.m':
                    options += ['-fobjc-arc']
                if name == 'CoreML' and file in ('MLNeural.mm','MLMIL.mm'):
                    # Optimize the actual CPU tensor loops without reassociating
                    # the model's floating-point operations or introducing FMA.
                    options += ['-O3', '-ffp-contract=off']
                if name == 'Accelerate' and file == 'BNNSGraph.mm':
                    options += ['-O2', '-ffp-contract=off']
                if name == 'AppKit' and file == 'NSLayoutConstraint.mm':
                    options += ['-O3', '-ffp-contract=off']
                objects.append(compile_file(root / 'src/frameworks' / name / file,
                               name + '-' + Path(file).stem, extra=options, cxx=cpp))
        if any(file.endswith('.mm') for file in sources):
            link_flags += [str(system.parent / 'libc++.1.dylib'), str(system.parent / 'libc++abi.dylib')]
        run(linker + ['-syslibroot', str(build / 'runtime'), *framework_search,
                      '-no_fixup_chains', '-dylib', '-install_name', install_name,
            *map(str, objects), *[str(images[d]) for d in dependencies],
            *link_flags, *([str(objc_runtime)] if sources else []), str(system), '-o', str(image)])
        if name in staged_names:
            published = dest / install_name.split('/Frameworks/', 1)[1]
            if not published.exists():
                published.parent.mkdir(parents=True, exist_ok=True)
                runtime_bundle = published.parents[2]
                for path, target in ((runtime_bundle / 'Versions/Current', letter),
                                     (runtime_bundle / name, 'Versions/Current/' + name)):
                    if not path.is_symlink():
                        path.symlink_to(target)
                # On a clean guest-only build the ObjC images are usable until
                # the Swift targets replace the copies. Keep the runtime relocatable.
                initial = published.with_name(name + '.initial')
                shutil.copyfile(image, initial)
                initial.chmod(image.stat().st_mode)
                initial.replace(published)
        for path, target in ((bundle / 'Versions/Current', letter), (bundle / name, 'Versions/Current/' + name)):
            if not path.is_symlink(): path.symlink_to(target)
        images[name] = image
        if name == 'Network':
            run(linker + ['-dylib', '-no_fixup_chains', '-install_name', '/usr/lib/libnetwork.dylib',
                          '-reexport_library', str(image), '-o', str(system.parent/'libnetwork.dylib')])
        if name == 'PackageKit':
            write_packagekit_resources(bundle, version)
        if name == 'SoundAnalysis':
            if not soundanalysis:
                raise RuntimeError('Explicit SoundAnalysis CPython/FFmpeg configuration is required')
            build_soundanalysis_resources(root, build, run=run, **soundanalysis)
    if only_frameworks is not None:
        return [images[name] for name in only_frameworks]
    # A separately linked dependency checks the selected ABI before executable
    # initializers/main; testing only the process's own main would miss ordering.
    target_constructor = build / 'probes/libguest_target_constructor.dylib'
    target_object = compile_file(root / 'tests/loader/guest/guest_target_constructor.m',
                                extra=flags + ['-fno-objc-arc'])
    run(linker + ['-no_fixup_chains', '-dylib', '-install_name', str(target_constructor),
                  str(target_object), str(images['Foundation']), str(images['CoreFoundation']),
                  str(objc_runtime), str(system), '-o', str(target_constructor)])
    for name, (framework, ownership) in PROBES.items():
        source = root / 'tests/loader/guest' / (name + '.m')
        if not source.exists():
            source = source.with_suffix('.mm')
        if not source.exists():
            source = source.with_suffix('.c')
        cpp = source.suffix == '.mm'
        # C probes still need the SDK include paths; only ObjC-specific flags
        # and the ownership switch belong to .m/.mm sources.
        options = flags + [ownership, '-I', str(build/'dispatch-source')] if source.suffix in ('.m','.mm') else flags
        if name == 'guest_target_auto':
            options += ['-target', 'x86_64-apple-macos15.0']
        if cpp:
            options += ['-std=c++20']
        obj = compile_file(source, extra=options, cxx=cpp)
        probe_linker = with_macos_deployment(linker, '15.0') if name == 'guest_target_auto' else linker
        run(probe_linker + ['-no_fixup_chains', '-e', '_main', str(obj), '-syslibroot', str(build / 'runtime'), *framework_search,
            *([flag for dependency in ('Foundation','CoreFoundation','CoreGraphics') for flag in ('-framework',dependency)] if name == 'imageio_write_gif' else []),
            *([flag for dependency in ('AppKit','Foundation','CoreFoundation','CoreGraphics') for flag in ('-framework',dependency)] if name in ('accessibility_client', 'finder_sync') else []),
            *([flag for dependency in ('Foundation','CoreFoundation','CoreVideo') for flag in ('-framework',dependency)] if name == 'coreml_values' else []),
            *([flag for dependency in ('Foundation','CoreFoundation') for flag in ('-framework',dependency)] if framework == 'Security' else []),
            *([flag for extra in ('Foundation', 'CoreFoundation', 'Security') for flag in ('-framework', extra)] if name == 'devicecheck_values' else []),
            *(['-framework','Foundation'] if name == 'cf_allocator_malloc' else []),
            *(['-framework','CoreFoundation'] if name in ('notification_queue','cfhost','foundation_bundle') else []),
            *(['-framework','Foundation'] if name == 'cfhost' else []),
            *(['-framework', 'Foundation', '-framework', 'CoreFoundation'] if name in ('mdquery_live', 'mdquery_catalog') else []),
            *(['-framework', 'Foundation'] if name == 'pdfkit_text' else []),
            *([flag for dependency in ('CoreText','CoreFoundation') for flag in ('-framework',dependency)] if name in ('text_layout','perf_text_preparation') else []),
            *(['-framework', 'CoreServices', '-framework', 'CoreFoundation'] if name == 'workspace' else []),
            *(['-framework','CoreGraphics'] if name in ('desktop_services', 'appkit_appearance') else []),
            '-framework', framework, *(['-framework', 'OpenGL'] if name in ('opengl_view','gpu_draw_batch') else []), *(['-framework', 'AudioToolbox'] if name == 'avaudio_pcm_data' else []), *([flag for dependency in ('Foundation','AVFAudio','CoreMedia') for flag in ('-framework',dependency)] if name == 'soundanalysis_smoke' else []), *(['-framework', 'CoreFoundation'] if name in ('iokit_registry','coreaudio_reconnect','cg_font_data') else []), *(['-framework', 'CoreGraphics'] if name == 'display_link' else []), *(['-framework', 'AppKit'] if framework == 'WebKit' or name == 'layer_tree' else []), *(['-framework', 'Foundation'] if framework in ('AppKit', 'WebKit', 'CoreData', 'NaturalLanguage', 'AVFAudio') or name in ('avaudio_umbrella', 'cf_nsrunloop', 'cf_text_values', 'cf_dictionary', 'cf_number_cache', 'cg_font_data', 'runloop_fairness', 'runloop_dispatch_wake', 'runloop_dispatch_nested', 'capture_devices', 'iokit_matching', 'iokit_registry', 'layer_tree', 'script_target', 'display_link', 'sparkle_support') else []),
            *(['-framework', 'Foundation'] if name in ('calendar_allocator','power_assertions','cf_bundle_version','files_reference','guest_identity','scdynamic_store_snapshot','color_space_conversion','bitmap_image_clip','platform_resource_values') else []),
            *(['-framework', 'CoreFoundation'] if name in ('keychain_callbacks', 'power_assertions') else []),
            *(['-framework', 'CoreFoundation'] if name in ('appkit_event_pump','scdynamic_store_snapshot','guest_target_profile','color_space_conversion','bitmap_image_clip','platform_resource_values') else []),
            *(['-framework', 'CoreAudio'] if name == 'audio_converter' else []),
            *(['-framework', 'OpenGL'] if name == 'display_link' else []),
            *([str(target_constructor), str(build / 'guest-objects/libHost.tbd')] if name == 'guest_target_profile' else []),
            *([flag for name in ('CoreAudio','CoreFoundation','Foundation') for flag in ('-framework',name)] if name=='audio_unit_output' else []),
            *([flag for extra in ('CoreVideo','CoreFoundation','Foundation') for flag in ('-framework',extra)] if name=='opengl_surface' else []),
            *([flag for extra in ('CoreMedia','CoreVideo','CoreFoundation','Foundation','IOSurface') for flag in ('-framework',extra)] if name in ('videotoolbox_decode','videotoolbox_hevc','videotoolbox_delayed','videotoolbox_policy') else []),
            *([flag for extra in ('CoreVideo','CoreFoundation','Foundation') for flag in ('-framework',extra)] if name in ('pixel_transfer','iosurface_storage_contract') else []),
            *([flag for dependency in ('Foundation','CoreFoundation','CoreGraphics') for flag in ('-framework',dependency)] if framework == 'CoreText' else []),
            *([str(system.parent / 'libc++.1.dylib'),str(system.parent / 'libc++abi.dylib')] if cpp else []),
            str(objc_runtime), str(system), '-o', str(build / 'probes' / name)])
    for name in ('metal_present', 'metal_transaction', 'metal_argument_dispatch', 'metal_threadgroup_memory', 'metal_barrier_regions'):
        metal_obj=compile_file(root/f'tests/loader/guest/{name}.m', name,
            extra=flags+['-fno-objc-arc','-I',str(root/'experimental/metal/include')])
        run(linker+['-no_fixup_chains','-e','_main',str(metal_obj),'-syslibroot',str(build/'runtime'),*framework_search,
            *[str(images[k])for k in ('MetalKit','Metal','QuartzCore','IOSurface','AppKit','Foundation','CoreFoundation')],
            str(objc_runtime),str(system),str(build/'guest-objects/libMetalHost.tbd'),'-o',str(build/'probes'/name)])
    lifecycle_obj=compile_file(root/'tests/loader/guest/metal_command_lifecycle.m',
        'metal_command_lifecycle', extra=flags+['-fno-objc-arc','-I',str(root/'experimental/metal/include')])
    run(linker+['-no_fixup_chains','-e','_main',str(lifecycle_obj),'-syslibroot',str(build/'runtime'),*framework_search,
        *[str(images[k])for k in ('Metal','QuartzCore','IOSurface','Foundation','CoreFoundation')],
        str(objc_runtime),str(system),str(build/'guest-objects/libMetalHost.tbd'),'-o',
        str(build/'probes/metal_command_lifecycle')])
    spatial_obj=compile_file(root/'tests/loader/guest/metal_fx_spatial.m','metal_fx_spatial',extra=flags+['-fno-objc-arc'])
    run(linker+['-no_fixup_chains','-e','_main',str(spatial_obj),'-syslibroot',str(build/'runtime'),*framework_search,
        *[str(images[k]) for k in ('MetalFX','Metal','Foundation')],str(objc_runtime),str(system),'-o',
        str(build/'probes/metal_fx_spatial')])
    archive_obj=compile_file(root/'tests/loader/guest/metal_binary_archive.m','metal_binary_archive',extra=flags+['-fno-objc-arc'])
    run(linker+['-no_fixup_chains','-e','_main',str(archive_obj),'-syslibroot',str(build/'runtime'),*framework_search,
        *[str(images[k]) for k in ('Metal','Foundation')],str(objc_runtime),str(system),'-o',
        str(build/'probes/metal_binary_archive')])
    shared_event_obj = compile_file(root/'tests/loader/guest/metal_shared_event.m',
        'metal_shared_event', extra=flags+['-fno-objc-arc'])
    run(linker+['-no_fixup_chains','-e','_main',str(shared_event_obj),'-syslibroot',str(build/'runtime'),*framework_search,
        *[str(images[k]) for k in ('Metal','Foundation')],str(system.parent/'system/libdispatch.dylib'),
        str(objc_runtime),str(system),'-o',str(build/'probes/metal_shared_event')])
    for name in ('metal_resource_heap','metal_pass_fence','metal_inline_bytes','metal_texture_blit'):
        obj = compile_file(root/f'tests/loader/guest/{name}.m',name,
            extra=flags+['-fno-objc-arc','-I',str(root/'experimental/metal/include')])
        run(linker+['-no_fixup_chains','-e','_main',str(obj),'-syslibroot',str(build/'runtime'),*framework_search,
            *[str(images[k]) for k in ('Metal','Foundation')],str(objc_runtime),str(system),'-o',
            str(build/'probes'/name)])
    obj = compile_file(root / 'tests/integration/cfrunloop_probe.c')
    run(linker + ['-no_fixup_chains', '-e', '_main', str(obj), str(images['CoreFoundation']),
                  str(system), '-o', str(build / 'probes/cfrunloop_probe')])
    return list(images.values())
