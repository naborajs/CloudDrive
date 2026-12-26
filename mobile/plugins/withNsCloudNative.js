const fs = require('fs');
const path = require('path');
const {
  withAndroidManifest,
  withAppBuildGradle,
  withDangerousMod,
  withGradleProperties,
  withMainApplication,
} = require('expo/config-plugins');

const KOTLIN_FILES = [
  'TransferKeepAliveService.kt',
  'TransferKeepAliveModule.kt',
  'NativeVideoPlayerViewManager.kt',
  'NativePdfViewManager.kt',
  'NsCloudNativePackage.kt',
];

function copyFile(src, dst) {
  fs.mkdirSync(path.dirname(dst), { recursive: true });
  fs.copyFileSync(src, dst);
}

const withNsCloudNative = (config) => {
  // 1. Copy custom Kotlin modules & XML resources into generated android/ project
  config = withDangerousMod(config, [
    'android',
    async (modConfig) => {
      const projectRoot = modConfig.modRequest.projectRoot;
      const platformRoot = modConfig.modRequest.platformProjectRoot;
      const srcDir = path.join(projectRoot, 'plugins', 'android');
      const pkg = (modConfig.android && modConfig.android.package) || 'me.naborajs.nsclouddrive';
      const javaDstDir = path.join(platformRoot, 'app', 'src', 'main', 'java', ...pkg.split('.'));

      for (const file of KOTLIN_FILES) {
        copyFile(path.join(srcDir, file), path.join(javaDstDir, file));
      }
      copyFile(
        path.join(srcDir, 'ids.xml'),
        path.join(platformRoot, 'app', 'src', 'main', 'res', 'values', 'ids.xml')
      );
      copyFile(
        path.join(srcDir, 'network_security_config.xml'),
        path.join(platformRoot, 'app', 'src', 'main', 'res', 'xml', 'network_security_config.xml')
      );
      const proguardSrc = path.join(srcDir, 'proguard-rules.pro');
      if (fs.existsSync(proguardSrc)) {
        copyFile(proguardSrc, path.join(platformRoot, 'app', 'proguard-rules.pro'));
      }
      return modConfig;
    },
  ]);

  // 2. Register NsCloudNativePackage() in MainApplication.kt (idempotent)
  config = withMainApplication(config, (modConfig) => {
    let contents = modConfig.modResults.contents;
    if (!contents.includes('NsCloudNativePackage()')) {
      const anchor = 'PackageList(this).packages.apply {';
      if (contents.includes(anchor)) {
        contents = contents.replace(anchor, `${anchor}\n          add(NsCloudNativePackage())`);
      } else {
        throw new Error('Could not find PackageList(this).packages.apply anchor in MainApplication.kt');
      }
    }
    modConfig.modResults.contents = contents;
    return modConfig;
  });

  // 3. Add networkSecurityConfig + TransferKeepAliveService (dataSync) to AndroidManifest.xml (idempotent)
  config = withAndroidManifest(config, (modConfig) => {
    const manifest = modConfig.modResults.manifest;
    const app = manifest.application && manifest.application[0];
    if (!app) return modConfig;

    app.$ = app.$ || {};
    app.$['android:networkSecurityConfig'] = '@xml/network_security_config';
    app.$['android:allowBackup'] = 'false';

    app.service = app.service || [];
    const svcName = '.TransferKeepAliveService';
    const hasSvc = app.service.some((s) => s.$ && s.$['android:name'] === svcName);
    if (!hasSvc) {
      app.service.push({
        $: {
          'android:name': svcName,
          'android:exported': 'false',
          'android:foregroundServiceType': 'dataSync',
        },
      });
    }
    return modConfig;
  });

  // 4. Enable V1+V2+V3 signing & optional CI keystore environment variables in app/build.gradle
  config = withAppBuildGradle(config, (modConfig) => {
    let g = modConfig.modResults.contents;
    if (!g.includes('enableV3Signing true')) {
      g = g.replace(
        /signingConfigs\s*\{\s*debug\s*\{([\s\S]*?)\n\s*\}/,
        (match, inner) => {
          let nextInner = inner;
          if (!nextInner.includes('enableV1Signing')) nextInner += '\n            enableV1Signing true';
          if (!nextInner.includes('enableV2Signing')) nextInner += '\n            enableV2Signing true';
          if (!nextInner.includes('enableV3Signing')) nextInner += '\n            enableV3Signing true';
          return `signingConfigs {\n        debug {${nextInner}\n        }`;
        }
      );
    }
    if (!g.includes('NSCD_KEYSTORE_PATH')) {
      g = g.replace(
        /signingConfigs\s*\{/,
        `signingConfigs {\n        nscdRelease {\n            def ksPath = System.getenv("NSCD_KEYSTORE_PATH")\n            if (ksPath != null && new File(ksPath).exists()) {\n                storeFile new File(ksPath)\n                storePassword System.getenv("NSCD_KEYSTORE_PASS") ?: "android"\n                keyAlias System.getenv("NSCD_KEY_ALIAS") ?: "androiddebugkey"\n                keyPassword System.getenv("NSCD_KEY_PASS") ?: "android"\n                enableV1Signing true\n                enableV2Signing true\n                enableV3Signing true\n            }\n        }`
      );
      g = g.replace(
        /(release\s*\{[\s\S]*?)signingConfig\s+signingConfigs\.debug/,
        `$1signingConfig (System.getenv("NSCD_KEYSTORE_PATH") != null && new File(System.getenv("NSCD_KEYSTORE_PATH")).exists()) ? signingConfigs.nscdRelease : signingConfigs.debug`
      );
    }
    if (!g.includes("enableShrinkResourcesInReleaseBuilds") || g.includes("findProperty('android.enableShrinkResourcesInReleaseBuilds') ?: 'false'")) {
      g = g.replace(
        "findProperty('android.enableMinifyInReleaseBuilds') ?: false",
        "findProperty('android.enableMinifyInReleaseBuilds') ?: true"
      );
      g = g.replace(
        "findProperty('android.enableShrinkResourcesInReleaseBuilds') ?: 'false'",
        "findProperty('android.enableShrinkResourcesInReleaseBuilds') ?: 'true'"
      );
    }
    modConfig.modResults.contents = g;
    return modConfig;
  });

  // 5. Explicitly set R8 minify + resource shrink in gradle.properties (overrides Expo prebuild defaults)
  config = withGradleProperties(config, (modConfig) => {
    const setProp = (key, value) => {
      const existing = modConfig.modResults.find((p) => p.type === 'property' && p.key === key);
      if (existing) {
        existing.value = value;
      } else {
        modConfig.modResults.push({ type: 'property', key, value });
      }
    };
    setProp('android.enableMinifyInReleaseBuilds', 'true');
    setProp('android.enableShrinkResourcesInReleaseBuilds', 'true');
    return modConfig;
  });

  return config;
};

module.exports = withNsCloudNative;
