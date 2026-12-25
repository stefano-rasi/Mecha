import * as THREE from 'three';

import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { clone as cloneSkeleton } from 'three/addons/utils/SkeletonUtils.js';

window.THREE = {
    ...THREE,
    GLTFLoader,
    cloneSkeleton
};
