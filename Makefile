TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless
ifeq ($(THEOS_PACKAGE_SCHEME),)
override THEOS_PACKAGE_SCHEME := rootless
endif
export THEOS_PACKAGE_SCHEME

ifeq ($(THEOS),)
$(error THEOS is not set; install Theos and export THEOS)
endif
ifeq ($(wildcard $(THEOS)/vendor/mod/$(THEOS_PACKAGE_SCHEME))$(wildcard $(THEOS)/mod/$(THEOS_PACKAGE_SCHEME)),)
$(error package scheme "$(THEOS_PACKAGE_SCHEME)" not supported by this Theos; update Theos (roothide needs roothide/theos))
endif

GS_CLANG := $(shell xcrun -sdk iphoneos -f clang 2>/dev/null)
ifeq ($(GS_CLANG),)
GS_CLANG := clang
endif
GS_PAC_CFLAGS := $(shell $(GS_CLANG) -target arm64e-apple-ios15.0 -fptrauth-objc-isa -Werror=unused-command-line-argument -fsyntax-only -x objective-c /dev/null >/dev/null 2>&1 && echo -fptrauth-objc-isa) $(shell $(GS_CLANG) -target arm64e-apple-ios15.0 -fno-ptrauth-objc-class-ro -Werror=unused-command-line-argument -fsyntax-only -x objective-c /dev/null >/dev/null 2>&1 && echo -fno-ptrauth-objc-class-ro)
GS_REL_CFLAGS := $(shell $(GS_CLANG) -target arm64e-apple-ios15.0 -Xclang -objc-relative-method-lists -Werror=unused-command-line-argument -fsyntax-only -x objective-c /dev/null >/dev/null 2>&1 && echo -Xclang -objc-relative-method-lists)
export GS_PAC_CFLAGS GS_LD_LDFLAGS

INSTALL_TARGET_PROCESSES := SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := gracesplit gracesplit-app

gracesplit_FILES := $(wildcard gracesplit/*.m)
gracesplit_CFLAGS := -fobjc-arc -fvisibility=hidden -Wno-unused-variable -Wno-unused-but-set-variable -Wno-unused-but-set-global -Wno-unused-function -Wno-unused-parameter -Wno-arc-retain-cycles -Wno-error=arc-performSelector-leaks -Wno-error=deprecated-declarations -Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration -Wno-error=nontrivial-memaccess -Wno-error=unused-result $(GS_PAC_CFLAGS) $(GS_REL_CFLAGS) -Igracesplit
gracesplit_LDFLAGS := $(GS_LD_LDFLAGS) -Wl,-x
gracesplit_FRAMEWORKS := UIKit QuartzCore CoreFoundation CoreGraphics CoreImage IOSurface

gracesplit-app_FILES := $(wildcard gracesplit-app/*.m)
gracesplit-app_CFLAGS := -fobjc-arc -fvisibility=hidden -Wno-unused-variable -Wno-unused-but-set-variable -Wno-unused-but-set-global -Wno-unused-function -Wno-unused-parameter -Wno-arc-retain-cycles -Wno-error=arc-performSelector-leaks -Wno-error=deprecated-declarations -Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration -Wno-error=nontrivial-memaccess -Wno-error=unused-result $(GS_PAC_CFLAGS) $(GS_REL_CFLAGS) -Igracesplit-app
gracesplit-app_LDFLAGS := $(GS_LD_LDFLAGS) -Wl,-x
gracesplit-app_FRAMEWORKS := UIKit QuartzCore CoreGraphics IOKit

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += gracesplitprefs
include $(THEOS_MAKE_PATH)/aggregate.mk

before-package::
	python3 tools/objc_isa.py $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit.dylib $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit-app.dylib $(THEOS_STAGING_DIR)/Library/PreferenceBundles/gracesplitprefs.bundle/gracesplitprefs
	python3 tools/pac.py $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit.dylib $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit-app.dylib $(THEOS_STAGING_DIR)/Library/PreferenceBundles/gracesplitprefs.bundle/gracesplitprefs
	$(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit.dylib
	$(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/gracesplit-app.dylib
	$(TARGET_CODESIGN) -S $(THEOS_STAGING_DIR)/Library/PreferenceBundles/gracesplitprefs.bundle/gracesplitprefs
