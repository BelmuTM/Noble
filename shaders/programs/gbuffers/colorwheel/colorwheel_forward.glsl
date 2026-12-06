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

#include "/include/atmospherics/atmosphere_header.glsl"

#if defined OVERWORLD_OR_END

    #include "/include/atmospherics/illuminance_fetch.glsl"

#endif

#if defined STAGE_VERTEX

    #define attribute in
    attribute vec4 at_tangent;
    attribute vec3 at_midBlock;
    attribute vec3 mc_Entity;

    flat out uint blockId;
    out vec2 textureCoords;
    out vec2 lightmapCoords;
    out vec3 scenePosition;
    out vec4 vertexColor;

    out mat3 tbn;

    flat out vec3 directIlluminance;
    flat out vec3 skyIlluminance;

    uniform float rcp240;

    void main() {
        textureCoords  = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
        lightmapCoords = gl_MultiTexCoord1.xy * rcp240;
        vertexColor    = gl_Color;
        
        vec3 viewPosition = (gl_ModelViewMatrix * gl_Vertex).xyz;
        vec3 viewNormal   = normalize(gl_NormalMatrix * gl_Normal);

        tbn[2] = mat3(gbufferModelViewInverse) * viewNormal;
        tbn[0] = mat3(gbufferModelViewInverse) * normalize(gl_NormalMatrix * at_tangent.xyz);
        tbn[1] = cross(tbn[0], tbn[2]) * sign(at_tangent.w);

        blockId = uint((mc_Entity.x - 1000.0) + 0.25);

        #if defined OVERWORLD_OR_END

            directIlluminance = DIRECT_ILLUMINANCE();
            skyIlluminance    = vec3(luminanceAP1(UNIFORM_SKY_ILLUMINANCE()));
            
        #endif

        scenePosition = transform(gbufferModelViewInverse, viewPosition);
        
        gl_Position    = project(gl_ProjectionMatrix, transform(gbufferModelView, scenePosition));
        gl_Position.xy = gl_Position.xy * RENDER_SCALE + (RENDER_SCALE - 1.0) * gl_Position.w;

        TAA_JITTER(gl_Position);
    }

#elif defined STAGE_FRAGMENT

    /* RENDERTARGETS: 1,0 */

    layout (location = 0) out uvec4 dataOut;
    layout (location = 1) out vec4 translucentsOut;

    flat in uint blockId;
    in vec2 textureCoords;
    in vec2 lightmapCoords;
    in vec3 scenePosition;
    in vec4 vertexColor;

    in mat3 tbn;

    flat in vec3 directIlluminance;
    flat in vec3 skyIlluminance;
    
    #include "/include/material/brdf.glsl"

    #if SHADOWS > 0
    
        #include "/include/fragment/shadows.glsl"

    #endif

    #include "/include/utility/sampling.glsl"

    #include "/include/post/exposure.glsl"

    uniform sampler2D gtexture;
    uniform sampler2D normals;
    uniform sampler2D specular;

    void main() {
        
        translucentsOut = vec4(0.0);

        #if DOWNSCALED_RENDERING == 1
            vec2 fragCoords = gl_FragCoord.xy * texelSize;
            if (!insideScreenBounds(fragCoords, RENDER_SCALE)) { return; }
        #endif

        vec4 albedoTexture = texture(gtexture, textureCoords);

        vec4 normalTexture   = texture(normals,  textureCoords);
        vec4 specularTexture = texture(specular, textureCoords);

        Material material;

        material.id = blockId;

        material.lightmap = lightmapCoords;

        float colorwheelAO;
        vec4 overlayColor;

        clrwl_computeFragment(albedoTexture, albedoTexture, material.lightmap, colorwheelAO, overlayColor);
        albedoTexture.rgb = mix(albedoTexture.rgb, overlayColor.rgb, overlayColor.a);

        // Hand light

        float handLight = computeHandLight(length(scenePosition));

        material.lightmap.x = max(handLight, material.lightmap.x);

        // Shadowmap

        vec4 shadowmap = vec4(1.0, 1.0, 1.0, 0.0);

        #if defined WORLD_OVERWORLD && SHADOWS > 0

            shadowmap = calculateShadowMapping(scenePosition, tbn[2], gl_FragCoord.z);

        #endif

        // LabPBR data decoding

        material.F0         = max(minF0, specularTexture.y);
        material.alpha      = saturate(hardcodedRoughness != 0.0 ? hardcodedRoughness : 1.0 - specularTexture.x);
        material.ao         = normalTexture.z;
        material.emission   = specularTexture.w * maxFloat8 < 254.5 ? specularTexture.w : 0.0;
        material.subsurface = saturate(specularTexture.z * (maxFloat8 / 190.0) - (65.0 / 190.0));

        material.albedo = albedoTexture.rgb;

        #if WHITE_WORLD == 1
            material.albedo = vec3(1.0);
        #endif

        material.normal = tbn[2];

        // Normal map decoding

        if (all(greaterThan(normalTexture, vec4(EPS)))) {
            
            material.normal.xy = normalTexture.xy * 2.0 - 1.0;
            material.normal.z  = fastSqrtN1(1.0 - saturate(dot(material.normal.xy, material.normal.xy)));
            material.normal    = tbn * material.normal;

        }

        // Forward diffuse lighting

        #if REFRACTIONS == 0
            bool shadeTranslucents = true;
        #else
            bool shadeTranslucents = material.F0 < minRefractionsF0;
        #endif

        if (shadeTranslucents) {

            material.albedo = SRGB_TO_WORKING_SPACE_ALBEDO(material.albedo);

            material.N = vec3(f0ToIOR(material.F0));
            material.K = vec3(0.0);

            translucentsOut.rgb = computeDiffuse(
                scenePosition,
                lightVectorWorld,
                material,
                shadowmap,
                directIlluminance,
                skyIlluminance,
                1.0,
                1.0
            );

            translucentsOut.rgb *= CURRENT_EXPOSURE();

            translucentsOut.a = albedoTexture.a;

        }

        // Material encoding

        vec2 encodedNormal = encodeUnitVector(normalize(material.normal));

        dataOut = storeMaterial(
            material.F0,
            material.alpha,
            material.ao,
            material.emission,
            material.subsurface,
            albedoTexture.rgb,
            encodedNormal,
            material.lightmap,
            1.0,
            blockId
        );
    }
    
#endif
