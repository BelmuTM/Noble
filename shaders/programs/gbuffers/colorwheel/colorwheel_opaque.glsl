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

    #define attribute in
    attribute vec4 at_tangent;
    attribute vec3 at_midBlock;
    attribute vec3 mc_Entity;
    attribute vec2 mc_midTexCoord;

    flat out uint blockId;
    out vec2 textureCoords;
    out vec2 lightmapCoords;

    #if POM > 0
        out vec2 texSize;
        out vec2 botLeft;
    #endif

    out vec3 viewPosition;
    out vec3 scenePosition;
    out vec4 vertexColor;

    out mat3 tbn;

    uniform float rcp240;

    void main() {
        textureCoords  = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
        lightmapCoords = gl_MultiTexCoord1.xy * rcp240;
        vertexColor    = gl_Color;

        blockId = uint((mc_Entity.x - 1000.0) + 0.25);

        #if POM > 0

            vec2 halfSize = abs(textureCoords - mc_midTexCoord);
            texSize       = halfSize * 2.0;
            botLeft       = mc_midTexCoord - halfSize;

        #endif

        viewPosition = transform(gl_ModelViewMatrix, gl_Vertex.xyz);

        tbn[2] = mat3(gbufferModelViewInverse) * normalize(gl_NormalMatrix * gl_Normal);
        tbn[0] = mat3(gbufferModelViewInverse) * normalize(gl_NormalMatrix * at_tangent.xyz);
        tbn[1] = cross(tbn[0], tbn[2]) * sign(at_tangent.w);
    
        scenePosition = transform(gbufferModelViewInverse, viewPosition);

        gl_Position    = project(gl_ProjectionMatrix, viewPosition);
        gl_Position.xy = gl_Position.xy * RENDER_SCALE + (RENDER_SCALE - 1.0) * gl_Position.w;

        TAA_JITTER(gl_Position);
    }

#elif defined STAGE_FRAGMENT

    /* RENDERTARGETS: 1 */

    layout (location = 0) out uvec4 dataOut;

    flat in uint blockId;
    
    in vec2 textureCoords;
    in vec2 lightmapCoords;

    #if POM > 0
        in vec2 texSize;
        in vec2 botLeft;
    #endif

    in vec3 viewPosition;
    in vec3 scenePosition;
    in vec4 vertexColor;

    in mat3 tbn;

    uniform sampler2D gtexture;
    uniform sampler2D normals;
    uniform sampler2D specular;

    #if POM > 0

        #include "/include/atmospherics/constants.glsl"
        #include "/include/fragment/parallax.glsl"

    #endif

    #if RAIN_PUDDLES == 1

        #include "/include/material/rain_puddles.glsl"

    #endif

    #if DIRECTIONAL_LIGHTMAP == 1

        #include "/include/fragment/directional_lightmap.glsl"

    #endif

    void main() {
        
        #if DOWNSCALED_RENDERING == 1
            vec2 fragCoords = gl_FragCoord.xy * texelSize;
            if (!insideScreenBounds(fragCoords, RENDER_SCALE)) { return; }
        #endif

        vec2 coords = textureCoords;

        float distanceFromPosition = length(scenePosition);

        // POM

        float parallaxSelfShadowing = 1.0;

        #if POM > 0

            mat2 texDeriv = mat2(dFdx(coords), dFdy(coords));

            #if POM_DEPTH_WRITE == 1
            
                gl_FragDepth = gl_FragCoord.z;

            #endif

            if (distanceFromPosition < POM_DISTANCE) {

                float height = 1.0, traceDistance = 0.0;
                vec2  shadowCoords = vec2(0.0);

                if (texture(normals, textureCoords).a < EPS || texture(gtexture, textureCoords).a < alphaTestThreshold) {
                    discard;
                    return;
                }

                coords = parallaxMapping(viewPosition, texDeriv, height, shadowCoords, traceDistance);

                if (saturate(coords) != coords) {
                    discard;
                    return;
                }

                #if POM_SHADOWING == 1

                    parallaxSelfShadowing = parallaxShadowing(shadowCoords, height, texDeriv);

                #endif

                #if POM_DEPTH_WRITE == 1

                    gl_FragDepth = projectDepth(unprojectDepth(gl_FragCoord.z) + traceDistance * POM_DEPTH);

                #endif
            }

        #endif

        vec4 albedoTexture = texture(gtexture, coords);

        #if WHITE_WORLD == 1
            albedoTexture.rgb = vec3(1.0);
        #endif

        // LabPBR data decoding

        vec2 lightmap = lightmapCoords;

        vec4 normalTexture   = texture(normals, coords);
        vec4 specularTexture = texture(specular, coords);

        float F0 		 = max(minF0, specularTexture.y);
        float ao 		 = normalTexture.z;
        float roughness  = saturate(hardcodedRoughness != 0.0 ? hardcodedRoughness : 1.0 - specularTexture.x);
        float emission   = specularTexture.w * maxFloat8 < 254.5 ? specularTexture.w : 0.0;
        float subsurface = saturate(specularTexture.z * (maxFloat8 / 190.0) - (65.0 / 190.0));

        vec3 normal = tbn[2];

        // Normal map decoding + directional lightmaps

        if (all(greaterThan(normalTexture, vec4(EPS)))) {

            normal.xy = normalTexture.xy * 2.0 - 1.0;
            normal.z  = fastSqrtN1(1.0 - saturate(dot(normal.xy, normal.xy)));
            normal    = tbn * normal;

            #if DIRECTIONAL_LIGHTMAP == 1

                lightmap = computeLightmap(scenePosition, normalize(normal));

            #endif

        }

        float colorwheelAO;
        vec4 overlayColor;

        clrwl_computeFragment(albedoTexture, albedoTexture, lightmap, colorwheelAO, overlayColor);
        albedoTexture.rgb = mix(albedoTexture.rgb, overlayColor.rgb, overlayColor.a);

        // Rain puddles

        #if RAIN_PUDDLES == 1

            if (wetness > 0.0 && biome_may_rain > 0.0 && isEyeInWater == 0) {

                float porosity = saturate(specularTexture.z * (maxFloat8 / 64.0));
                
                rainPuddles(scenePosition, tbn[2], lightmapCoords, porosity, albedoTexture.rgb, normal, F0, roughness);

            }

        #endif

        // Material encoding

        vec2 encodedNormal = encodeUnitVector(normalize(normal));

        dataOut = storeMaterial(
            F0,
            roughness,
            ao,
            emission,
            subsurface,
            albedoTexture.rgb,
            encodedNormal,
            lightmap,
            parallaxSelfShadowing,
            blockId
        );
    }

#endif
