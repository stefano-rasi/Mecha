import * as THREE from 'three';

import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { Sky } from 'three/addons/objects/Sky.js';
import { CSM } from 'three/addons/csm/CSM.js';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { GTAOPass } from 'three/addons/postprocessing/GTAOPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';
import { ShaderPass } from 'three/addons/postprocessing/ShaderPass.js';

import RAPIER from '@dimforge/rapier3d-compat';

window.THREE = {
    ...THREE,
    GLTFLoader,
    Sky,
    CSM,
    EffectComposer,
    RenderPass,
    GTAOPass,
    UnrealBloomPass,
    OutputPass,
    ShaderPass
};

// Physics (WebAssembly): the game starts once this promise resolves.
window.RAPIER = RAPIER;
window.physicsReady = RAPIER.init();
