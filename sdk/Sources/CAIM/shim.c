/* CAIM 是纯头文件模块（aim_unified.h + module.modulemap），本身没有任何编译单元。
 *
 * Xcode 16.4 的 SwiftPM 集成会把每个 package target 编成单个对象文件
 * （Products/<config>/<Target>.o），再参与 App 的链接。只有头文件的 target
 * 不会产出 CAIM.o，链接阶段就会报：
 *   error: Build input file cannot be found: .../Debug-iphonesimulator/CAIM.o
 *
 * 因此这里放一个空的编译单元（只包含公共头，顺带校验头文件可编译）。
 * 不定义任何符号，不参与链接语义，AIMCore.xcframework 仍提供全部实现。
 *
 * 这是相对上游发布包的**唯一**本地补丁，见 VENDORED.md「本地补丁」一节。
 */
#include "aim_unified.h"
