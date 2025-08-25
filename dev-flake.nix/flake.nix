{
  	description = "A very basic flake";

 	inputs = {
  		nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
  		flake-utils.url = "github:numtide/flake-utils";
  		
  		zig-overlay.url = "github:mitchellh/zig-overlay";
  		zig-overlay.inputs.nixpkgs.follows = "nixpkgs";

  		zls.url = "github:zigtools/zls";
  		zls.inputs.nixpkgs.follows = "nixpkgs";
  	};

  	outputs = { self, nixpkgs, flake-utils, zig-overlay, zls }: 
  		flake-utils.lib.eachDefaultSystem (system:
  			let
  				pkgs = nixpkgs.legacyPackages.${system};

  				zig = zig-overlay.packages.${system}.master;
    		in
			{
				devShells.default = pkgs.mkShell {
					buildInputs = with pkgs; [
						neovim
						sdl3

						mesa
  					libGL
  					libGLU
  					xorg.libX11
  					xorg.libXext
  					xorg.libXrandr
  					xorg.libXinerama
  					xorg.libXcursor
  					xorg.libXi
  					wayland
  					wayland-protocols
  					libxkbcommon

  					vulkan-headers
    				vulkan-loader
    				vulkan-validation-layers
    				vulkan-tools        # vulkaninfo
    				shaderc             # GLSL to SPIRV compiler - glslc
    				renderdoc           # Graphics debugger
    				tracy               # Graphics profiler
    				vulkan-tools-lunarg # vkconfig					] ++ [
						zig
						zls.packages.${system}.zls

						lldb
					];

					shellHook = ''
    				export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath (with pkgs; [
      				mesa
      				libGL
      				xorg.libX11
      				wayland
    				])}":$LD_LIBRARY_PATH
    				export VK_LAYER_PATH="${pkgs.vulkan-validation-layers}/share/vulkan/explicit_layer.d"
						${pkgs.nushell}/bin/nu
  				'';
				};
			});
}
