// swift-tools-version: 5.8
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "uN",
	platforms: [
		.iOS(.v12),
		.macOS(.v10_15),
		.tvOS(.v12),
		.watchOS(.v8),
		.custom("xros", versionString: "1.3")
	],
	products: [
		.library(
			name: "uN",
			targets: ["uN"]
		),
		.library(
			name: "uNSwift",
			targets: ["uNSwift"]
		),
	],
	dependencies: [
		.package(url: "https://github.com/krzyzanowskim/OpenSSL", from: "3.3.3001")
	],
	targets: [
		.target(
			name: "uN",
			dependencies: [
				.product(name: "OpenSSL", package: "OpenSSL")
			],
			path: "src",
			exclude: [
				"common/archive.cpp",
				"uN_cli.cpp",
				"uN_ext_cli.cpp",
				"choma"
			],
			sources: [
				"archo.cpp",
				"bundle.cpp",
				"macho.cpp",
				"openssl.cpp",
				"openssl_tools.mm",
				"signing.cpp",
				"uN.mm",
				"common/base64.cpp",
				"common/fs.cpp",
				"common/json.cpp",
				"common/log.cpp",
				"common/sha.cpp",
				"common/timer.cpp",
				"common/util.cpp"
			],
			publicHeadersPath: "include",
			cxxSettings: [
				.headerSearchPath("."),
				.headerSearchPath("common"),
				.unsafeFlags(["-std=c++17"])
			],
			linkerSettings: [
				.linkedFramework("OpenSSL"),
			]
		),
		.target(
			name: "uNSwift",
			dependencies: [
				"uN"
			],
			path: "Sources",
			sources: [
				"uN.swift"
			]
		)
	]
)
