{{flutter_js}}
{{flutter_build_config}}

// 前に「1 年間保存」で配った main.dart.js を使わせない（index.html の ?v=2 とそろえる）
_flutter.buildConfig.builds.forEach((build) => {
  if (build.mainJsPath) build.mainJsPath += "?v=2";
});

_flutter.loader.load();
