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

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME := gracesplitprefs

gracesplitprefs_FILES := $(wildcard *.m)
gracesplitprefs_CFLAGS := -fobjc-arc -Wno-unused-variable -Wno-unused-but-set-variable -Wno-unused-function -Wno-unused-parameter -Wno-arc-retain-cycles -Wno-error=arc-performSelector-leaks -Wno-error=deprecated-declarations -Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration -Wno-error=nontrivial-memaccess -Wno-error=unused-result $(GS_PAC_CFLAGS) $(GS_REL_CFLAGS)
gracesplitprefs_LDFLAGS := -Wl,-x -Wl,-undefined,dynamic_lookup -Wl,-unexported_symbol,'_OBJC_IVAR_$$_GSLinkListCell._accessory' -Wl,-unexported_symbol,'_OBJC_IVAR_$$_GSLinkListCell._chevron' -Wl,-unexported_symbol,'_OBJC_IVAR_$$_GSLinkListCell._valueLabel' -Wl,-unexported_symbol,'_OBJC_IVAR_$$_GSSegmentCell._seg'
gracesplitprefs_FRAMEWORKS := UIKit QuartzCore CoreFoundation
# Preferences.framework is supplied by the Settings process at runtime.
# It is not shipped in the macOS Xcode SDK, so do not pass -framework Preferences.
gracesplitprefs_INSTALL_PATH := /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
