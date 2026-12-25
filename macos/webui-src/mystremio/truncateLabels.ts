/** "English, German, +3" once a list of names gets too long for its button. */
const truncateLabels = (labels: string[], max = 28) => {
    for (let count = 1; count <= labels.length; count++) {
        const rest = labels.length - count;
        const text = labels.slice(0, count).join(', ') + (rest > 0 ? `, +${rest}` : '');
        if (text.length > max && count > 1) {
            return `${labels.slice(0, count - 1).join(', ')}, +${rest + 1}`;
        }
    }
    return labels.join(', ');
};

export default truncateLabels;
