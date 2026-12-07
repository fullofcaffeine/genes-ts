import {Register} from "../../genes/Register.js"

/**
 * Options passed to `fs/promises.mkdir`.
 */
export type FsMkdirOptions = {
	recursive: boolean
}

/**
 * Subset of Node's `fs.Stats` needed to check static asset directories.
 */
export type FsStats = {
	isDirectory: () => boolean
}
