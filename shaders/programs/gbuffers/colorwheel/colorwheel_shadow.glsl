/********************************************************************************/
/*                                                                              */
/*    Noble Shaders                                                             */
/*    Copyright (C) 2026  Belmu                                                 */
/*                                                                              */
/*    This program is free software: you can redistribute it and/or modify      */
/*    it under the terms of the GNU General Public License as published by      */
/*    the Free Software Foundation, either version 3 of the License, or         */
/*    (at your option) any later version.                                       */
/*                                                                              */
/*    This program is distributed in the hope that it will be useful,           */
/*    but WITHOUT ANY WARRANTY; without even the implied warranty of            */
/*    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the             */
/*    GNU General Public License for more details.                              */
/*                                                                              */
/*    You should have received a copy of the GNU General Public License         */
/*    along with this program.  If not, see <https://www.gnu.org/licenses/>.    */
/*                                                                              */
/********************************************************************************/

#include "/settings.glsl"
#include "/include/taau_scale.glsl"

#include "/include/common.glsl"

#if defined STAGE_VERTEX

    out vec2 textureCoords;
    out vec4 vertexColor;

    #if ANIMATIONS_ENABLED
        uniform float rcp240;
    #endif

    void main() {
        textureCoords = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
        vertexColor   = gl_Color;

        gl_Position = ftransform();

        gl_Position.xyz = distortShadowSpace(gl_Position.xyz);
    }
    
#elif defined STAGE_FRAGMENT

    /* RENDERTARGETS: 0 */

    layout (location = 0) out vec4 shadowmapOut;

    in vec2 textureCoords;
    in vec4 vertexColor;

    uniform sampler2D gtexture;

    void main() {

        vec4 albedoTexture = texture(gtexture, textureCoords);

        #if WHITE_WORLD == 1
            albedoTexture.rgb = vec3(1.0);
        #endif

        vec2 lightmapCoords;
        float colorwheelAO;
        vec4 overlayColor;

        clrwl_computeFragment(albedoTexture, albedoTexture, lightmapCoords, colorwheelAO, overlayColor);
        albedoTexture.rgb = mix(albedoTexture.rgb, overlayColor.rgb, overlayColor.a);

        shadowmapOut = albedoTexture;
    }
    
#endif
