export function dateInputValue(date: Date) {
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    return `${date.getFullYear()}-${month}-${day}`;
}

export function formatDate(date: string) {
    const [year, month, day] = date.split('-');
    return `${day}.${month}.${year}`;
}
